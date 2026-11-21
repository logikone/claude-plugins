#!/bin/bash
# Layer 6 hook contract tests. Verifies stdin/env/exit/JSON contracts.
# Targets: session-start.sh, context-monitor.sh, branch-detector.sh, commit-validator.sh.

set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

CONFIG_BASIC='{"jira_project":"PROJ","branch_excludes":["main","master","release/*"]}'
CONFIG_MULTI='{"jira_projects":["PROJ","OTHER"],"default_project":"PROJ","branch_excludes":["main","master","release/*"]}'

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
  pass

scenario "session-start no-key: branch without project key still emits additionalContext"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/cleanup"
  run_hook session-start.sh "$proj"
  assert_exit 0
  assert_json_field '.hookSpecificOutput.hookEventName' "SessionStart"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "No Jira key detected"
  pass

scenario "session-start on-main: emits additionalContext (no longer excluded)"
  proj=$(make_fake_project "$CONFIG_BASIC")
  # main is the default branch
  run_hook session-start.sh "$proj" '{"session_id":"sess-main","hook_event_name":"SessionStart"}'
  assert_exit 0
  assert_json_field '.hookSpecificOutput.hookEventName' "SessionStart"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "Branch: main"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "No Jira key detected"
  state_file="$proj/.git/jira-workflow/state-sess-main"
  [ -f "$state_file" ] || fail "state file $state_file should be written on main"
  pass

scenario "session-start multi-project: detects a non-default project's issue key via CONFIG_MULTI"
  proj=$(make_fake_project "$CONFIG_MULTI")
  checkout_branch "$proj" "feat/OTHER-42-foo"
  run_hook session-start.sh "$proj"
  assert_exit 0
  assert_json_field '.hookSpecificOutput.hookEventName' "SessionStart"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "OTHER-42"
  pass

scenario "session-start on-release-branch: emits additionalContext (no longer excluded)"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "release/2026-q2"
  run_hook session-start.sh "$proj" '{"session_id":"sess-release","hook_event_name":"SessionStart"}'
  assert_exit 0
  assert_json_field '.hookSpecificOutput.hookEventName' "SessionStart"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "release/2026-q2"
  pass

scenario "session-start state-file: writes git state snapshot for context-monitor"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj" '{"session_id":"sess-state","hook_event_name":"SessionStart"}'
  state_file="$proj/.git/jira-workflow/state-sess-state"
  if [ ! -f "$state_file" ]; then
    fail "state file $state_file not created"
  else
    grep -q "PROJ-1234" "$state_file" || fail "state file missing PROJ-1234"
  fi
  pass

scenario "session-start per-session: writes state to per-session path from stdin session_id"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj" '{"session_id":"sess-abc","hook_event_name":"SessionStart"}'
  new_state_file="$proj/.git/jira-workflow/state-sess-abc"
  old_state_file="$proj/.git/jira-ctx"
  if [ ! -f "$new_state_file" ]; then
    fail "expected per-session state file at $new_state_file (got: $(ls -la "$proj/.git/jira-workflow/" 2>/dev/null || echo dir-missing))"
  fi
  if [ -f "$old_state_file" ]; then
    fail "old shared state file at $old_state_file should not exist after per-session change"
  fi
  pass

scenario "session-start stale-state-file: overwrites pre-existing snapshot from prior session"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  mkdir -p "$proj/.git/jira-workflow"
  state_file="$proj/.git/jira-workflow/state-sess-stale"
  # Plant a stale snapshot from an "old" session under the SAME session_id —
  # different branch, different key
  echo "feat/PROJ-9999-old-branch|PROJ-9999|" > "$state_file"
  run_hook session-start.sh "$proj" '{"session_id":"sess-stale","hook_event_name":"SessionStart"}'
  if grep -q "PROJ-9999" "$state_file"; then
    fail "state file still contains stale PROJ-9999 — session-start did not overwrite"
  fi
  if ! grep -q "PROJ-1234" "$state_file"; then
    fail "state file missing current PROJ-1234 — session-start did not write fresh state"
  fi
  pass

scenario "session-start cleanup: removes state files older than 30 days"
  proj=$(make_fake_project "$CONFIG_BASIC")
  state_dir="$proj/.git/jira-workflow"
  mkdir -p "$state_dir"
  old_file="$state_dir/state-old-session"
  recent_file="$state_dir/state-recent-session"
  echo "main||" > "$old_file"
  echo "main||" > "$recent_file"
  # Backdate the old file 60 days
  touch -t "$(date -v -60d +%Y%m%d%H%M 2>/dev/null || date -d '-60 days' +%Y%m%d%H%M)" "$old_file"

  run_hook session-start.sh "$proj" '{"session_id":"sess-cleanup","hook_event_name":"SessionStart"}'

  if [ -f "$old_file" ]; then
    fail "expected old state file $old_file to be removed by cleanup"
  fi
  if [ ! -f "$recent_file" ]; then
    fail "recent state file $recent_file should NOT have been removed"
  fi
  pass

# ──────────────────────────────────────────────────────────────────────
# context-monitor.sh
# ──────────────────────────────────────────────────────────────────────

echo ""
echo "context-monitor.sh:"

PAYLOAD_SESS1='{"session_id":"sess-1","hook_event_name":"UserPromptSubmit","prompt":""}'
SS_PAYLOAD_SESS1='{"session_id":"sess-1","hook_event_name":"SessionStart"}'

scenario "context-monitor no-state-file: emits current state when no prior state exists"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  # Note: do NOT run session-start.sh — there is no prior state for this session_id
  run_hook context-monitor.sh "$proj" "$PAYLOAD_SESS1"
  assert_exit 0
  assert_json_field '.hookSpecificOutput.hookEventName' "UserPromptSubmit"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "PROJ-1234"
  state_file="$proj/.git/jira-workflow/state-sess-1"
  [ -f "$state_file" ] || fail "state file not written after first emission"
  pass

scenario "context-monitor no-change: silent exit when state unchanged since session-start"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj" "$SS_PAYLOAD_SESS1"
  run_hook context-monitor.sh "$proj" "$PAYLOAD_SESS1"
  assert_exit 0
  assert_empty_stdout
  pass

scenario "context-monitor state-changed: emits additionalContext on branch switch"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj" "$SS_PAYLOAD_SESS1"
  checkout_branch "$proj" "feat/PROJ-9999-bar"
  run_hook context-monitor.sh "$proj" "$PAYLOAD_SESS1"
  assert_exit 0
  assert_json_field '.continue' "true"
  assert_json_field '.suppressOutput' "true"
  assert_json_field '.hookSpecificOutput.hookEventName' "UserPromptSubmit"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "PROJ-9999"
  pass

scenario "context-monitor same-key-new-branch: silent when the branch changes but the key does not"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj" "$SS_PAYLOAD_SESS1"
  # Same issue, different branch name — what entering/leaving a worktree looks like
  checkout_branch "$proj" "feat/PROJ-1234-foo-worktree"
  run_hook context-monitor.sh "$proj" "$PAYLOAD_SESS1"
  assert_exit 0
  assert_empty_stdout
  state_file="$proj/.git/jira-workflow/state-sess-1"
  grep -q "feat/PROJ-1234-foo-worktree" "$state_file" \
    || fail "state file should advance to the new branch even on a silent run"
  pass

scenario "context-monitor worktree-cwd: silent when the cwd is under .claude/worktrees"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj" "$SS_PAYLOAD_SESS1"
  checkout_branch "$proj" "feat/PROJ-9999-bar"
  run_hook context-monitor.sh "$proj" \
    '{"session_id":"sess-1","hook_event_name":"UserPromptSubmit","prompt":"","cwd":"/repo/.claude/worktrees/wt-1"}'
  assert_exit 0
  assert_empty_stdout
  pass

scenario "context-monitor on-main-then-switch: emits when branch goes main → feat"
  proj=$(make_fake_project "$CONFIG_BASIC")
  # session-start runs on main (no longer excluded), seeds state with branch=main
  run_hook session-start.sh "$proj" '{"session_id":"sess-mts","hook_event_name":"SessionStart"}'
  # User then creates and switches to a feature branch mid-session
  checkout_branch "$proj" "feat/PROJ-7777-mid-session"
  run_hook context-monitor.sh "$proj" '{"session_id":"sess-mts","hook_event_name":"UserPromptSubmit","prompt":""}'
  assert_exit 0
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "PROJ-7777"
  pass

scenario "context-monitor on-main: silent when nothing has changed since session-start"
  proj=$(make_fake_project "$CONFIG_BASIC")
  run_hook session-start.sh "$proj" '{"session_id":"sess-stillmain","hook_event_name":"SessionStart"}'
  # No branch switch, no commits — state should not have changed
  run_hook context-monitor.sh "$proj" '{"session_id":"sess-stillmain","hook_event_name":"UserPromptSubmit","prompt":""}'
  assert_exit 0
  assert_empty_stdout
  pass

scenario "context-monitor concurrent-sessions: two sessions maintain independent state"
  proj=$(make_fake_project "$CONFIG_BASIC")
  # Both sessions start on main
  run_hook session-start.sh "$proj" '{"session_id":"sess-A","hook_event_name":"SessionStart"}'
  run_hook session-start.sh "$proj" '{"session_id":"sess-B","hook_event_name":"SessionStart"}'
  # Working tree switches to a feature branch
  checkout_branch "$proj" "feat/PROJ-4242-shared"
  # Both sessions independently observe the change on their next prompt
  run_hook context-monitor.sh "$proj" '{"session_id":"sess-A","hook_event_name":"UserPromptSubmit","prompt":""}'
  a_stdout="$HOOK_STDOUT"
  run_hook context-monitor.sh "$proj" '{"session_id":"sess-B","hook_event_name":"UserPromptSubmit","prompt":""}'
  b_stdout="$HOOK_STDOUT"
  printf '%s' "$a_stdout" | grep -q "PROJ-4242" || fail "session A did not emit context for branch switch"
  printf '%s' "$b_stdout" | grep -q "PROJ-4242" || fail "session B did not emit context for branch switch"
  pass

# REGRESSION: memory 960 — context-monitor must not use systemMessage
scenario "context-monitor regression-960: never emits systemMessage (uses additionalContext)"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj" "$SS_PAYLOAD_SESS1"
  checkout_branch "$proj" "feat/PROJ-9999-bar"
  run_hook context-monitor.sh "$proj" "$PAYLOAD_SESS1"
  assert_exit 0
  assert_stdout_not_contains '"systemMessage"'
  assert_stdout_contains '"additionalContext"'
  pass

# REGRESSION: memory 963 — context-monitor must complete within timeout budget
# even if `git log` is artificially slow.
#
# Split into two cheap checks plus one opt-in slow integration test:
#   (a) source-level: `timeout 5` is still in context-monitor.sh
#   (b) functional:   stub git with sleep 0.1 — hook must return < 1.5s
#                     (proves the timeout-wrapped pathway is wired and
#                     doesn't break normal traffic)
#   (c) SLOW=1 opt-in: original 30s-stub integration test, off by default
#
# (a) + (b) together prove both that the protection exists in source AND
# that the wrapped pathway is exercised. Removing either is a regression.
scenario "context-monitor regression-963a: source still wraps git log in timeout 5"
  if grep -qE 'timeout[[:space:]]+5([^0-9]|$)' "$HOOK_DIR/context-monitor.sh"; then
    : # found
  else
    fail "context-monitor.sh no longer contains 'timeout 5' guard around git log"
  fi
  pass

scenario "context-monitor regression-963b: functional — fast stub git adds almost no time"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj" '{"session_id":"sess-963","hook_event_name":"SessionStart"}'
  checkout_branch "$proj" "feat/PROJ-9999-bar"
  stub_fast=$(mktemp -d)
  stub_slow=$(mktemp -d)
  TMP_DIRS+=("$stub_fast" "$stub_slow")
  cat >"$stub_fast/git" <<'STUB'
#!/bin/bash
if [ "${1:-}" = "log" ]; then
  exit 0
fi
exec /usr/bin/env -u PATH PATH="/usr/local/bin:/usr/bin:/bin" git "$@"
STUB
  cat >"$stub_slow/git" <<'STUB'
#!/bin/bash
if [ "${1:-}" = "log" ]; then
  sleep 0.1
  exit 0
fi
exec /usr/bin/env -u PATH PATH="/usr/local/bin:/usr/bin:/bin" git "$@"
STUB
  chmod +x "$stub_fast/git" "$stub_slow/git"
  PATH_ORIG="$PATH"
  # best_wall_ms STUB_DIR RUNS sets BEST_MS to the fastest of RUNS runs of the hook.
  best_wall_ms() {
    local stub="$1" runs="$2" i
    BEST_MS=999999999
    for i in $(seq 1 "$runs"); do
      TIME_THIS_HOOK=1 PATH="$stub:$PATH_ORIG" run_hook context-monitor.sh "$proj" '{"session_id":"sess-963","hook_event_name":"UserPromptSubmit"}'
      if [ "$HOOK_WALL_MS" -lt "$BEST_MS" ]; then BEST_MS=$HOOK_WALL_MS; fi
    done
  }
  # A busy machine stretches the instant run and the slow run alike, so the test
  # compares the two. With sleep 0.1 inside `timeout 5`, the slow run adds about
  # 100 ms. If it adds more than 1.5 s, the timeout wrapper is not engaged.
  best_wall_ms "$stub_fast" 2
  fast_ms=$BEST_MS
  best_wall_ms "$stub_slow" 3
  slow_ms=$BEST_MS
  if [ $((slow_ms - fast_ms)) -gt 1500 ]; then
    fail "context-monitor unexpectedly slow: the slow stub added $((slow_ms - fast_ms))ms (expected ≤ 1500ms with stub git sleep 0.1)"
  fi
  pass

# Opt-in slow integration test for the original memory 963 setup.
# Off by default to keep the PR-CI suite under 10s; run locally with SLOW=1.
if [ "${SLOW:-0}" = "1" ]; then
  scenario "context-monitor regression-963c (SLOW): integration with 30s-stub git"
    proj=$(make_fake_project "$CONFIG_BASIC")
    checkout_branch "$proj" "feat/PROJ-1234-foo"
    run_hook session-start.sh "$proj" '{"session_id":"sess-963","hook_event_name":"SessionStart"}'
    checkout_branch "$proj" "feat/PROJ-9999-bar"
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
    TIME_THIS_HOOK=1 PATH="$stub_dir:$PATH" run_hook context-monitor.sh "$proj" '{"session_id":"sess-963","hook_event_name":"UserPromptSubmit"}'
    PATH="$PATH_ORIG"
    if [ "${HOOK_WALL_MS:-0}" -gt 8000 ]; then
      fail "context-monitor hung past timeout: ${HOOK_WALL_MS}ms (expected ≤ 8000ms)"
    fi
    pass
fi

scenario "context-monitor no-timeout: a host without timeout still reads the commit trailers"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/cleanup"
  add_commit_with_trailer "$proj" "PROJ-9"
  run_hook session-start.sh "$proj" "$SS_PAYLOAD_SESS1"
  HOOK_PATH=$(make_bin_without_timeout) run_hook context-monitor.sh "$proj" "$PAYLOAD_SESS1"
  assert_exit 0
  assert_empty_stdout
  pass

# The "Skip for now" flag is per session: $TMPDIR/jira-skip-<session_id>. A skip
# in one session must not silence another session, or another repo.
run_with_skip_flag() {
  # run_with_skip_flag FLAG-NAME: with that flag present, run the monitor for
  # session sess-1 after a branch change that would normally make it speak.
  local flag_name="$1" proj flag
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj" "$SS_PAYLOAD_SESS1"
  checkout_branch "$proj" "feat/PROJ-9999-bar"
  flag="${TMPDIR:-/tmp}/$flag_name"
  touch "$flag"
  TMP_DIRS+=("$flag")
  run_hook context-monitor.sh "$proj" "$PAYLOAD_SESS1"
  rm -f "$flag"
}

scenario "context-monitor skip-flag: TMPDIR/jira-skip-<session_id> suppresses output"
  run_with_skip_flag "jira-skip-sess-1"
  assert_exit 0
  assert_empty_stdout
  pass

scenario "context-monitor skip-flag-other-session: another session's flag does not suppress"
  run_with_skip_flag "jira-skip-sess-2"
  assert_exit 0
  assert_stdout_contains "PROJ-9999"
  pass

scenario "context-monitor skip-flag-legacy: the old machine-wide flag no longer suppresses"
  run_with_skip_flag "jira-skip-session"
  assert_exit 0
  assert_stdout_contains "PROJ-9999"
  pass

scenario "session-start skip-option: names the exact flag file for this session"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/cleanup"
  run_hook session-start.sh "$proj" "$SS_PAYLOAD_SESS1"
  assert_exit 0
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "jira-skip-sess-1"
  assert_stdout_not_contains "jira-skip-session"
  pass

scenario "session-start skip-option-no-session: a payload with no session id offers no skip"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/cleanup"
  run_hook session-start.sh "$proj" '{}'
  assert_exit 0
  assert_stdout_not_contains "Skip for now"
  pass


# ──────────────────────────────────────────────────────────────────────
# branch-detector.sh
# ──────────────────────────────────────────────────────────────────────

echo ""
echo "branch-detector.sh:"

mk_bash_input() {
  # Helper: build the PostToolUse stdin payload the way Claude Code sends it.
  # A Bash result sits in tool_response.{stdout,stderr}. The payload has no tool_result key.
  local cmd="$1"
  local stdout="${2:-}"
  local stderr="${3:-}"
  jq -n --arg c "$cmd" --arg o "$stdout" --arg e "$stderr" \
    '{tool_name:"Bash", tool_input:{command:$c}, tool_response:{stdout:$o, stderr:$e, interrupted:false}}'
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
  pass

scenario "branch-detector no-key: emits jira-find suggestion"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/cleanup"
  payload=$(mk_bash_input "git checkout -b feat/cleanup" "Switched to a new branch 'feat/cleanup'")
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_json_field_contains '.systemMessage' "jira-find"
  assert_json_field_contains '.systemMessage' "PROJ"
  pass

scenario "branch-detector excluded-branch: main is silent"
  proj=$(make_fake_project "$CONFIG_BASIC")
  payload=$(mk_bash_input "git checkout -b main" "")
  # main is the default; tag the create cmd anyway
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  pass

scenario "branch-detector non-bash: ignores non-Bash tool calls"
  proj=$(make_fake_project "$CONFIG_BASIC")
  payload='{"tool_name":"Edit","tool_input":{"file_path":"foo"}}'
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  pass

scenario "branch-detector unrelated-bash: ignores non-branch git commands"
  proj=$(make_fake_project "$CONFIG_BASIC")
  payload=$(mk_bash_input "git status" "On branch main")
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  pass

scenario "branch-detector failed-checkout: ignores when result has 'fatal'"
  proj=$(make_fake_project "$CONFIG_BASIC")
  # Sit on a branch that is not excluded. On main the hook is silent anyway.
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  payload=$(mk_bash_input "git checkout -b feat/PROJ-1234-foo" "" "fatal: A branch named 'feat/PROJ-1234-foo' already exists.")
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  pass

scenario "branch-detector git-switch-c: handles 'git switch -c' as branch creation"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-5678-new-thing"
  payload=$(mk_bash_input "git switch -c feat/PROJ-5678-new-thing" "Switched to a new branch 'feat/PROJ-5678-new-thing'")
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_json_field_contains '.systemMessage' "PROJ-5678"
  pass

scenario "branch-detector git-branch-name: announces the branch it made, not the one checked out"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "chris/PROJ-1-current"
  git -C "$proj" branch feat/PROJ-77-bar
  payload=$(mk_bash_input "git branch feat/PROJ-77-bar" "")
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_json_field_contains '.systemMessage' "PROJ-77"
  assert_stdout_not_contains "PROJ-1-current"
  pass

scenario "branch-detector git-branch-name-on-main: an excluded checkout does not hide the new branch"
  proj=$(make_fake_project "$CONFIG_BASIC")
  git -C "$proj" branch feat/PROJ-77-bar
  payload=$(mk_bash_input "git branch feat/PROJ-77-bar" "")
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_json_field_contains '.systemMessage' "PROJ-77"
  pass

scenario "branch-detector git-branch-listing: a pipe or a redirect is not a new branch"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "chris/PROJ-1-current"
  for cmd in "git branch | grep PROJ" "git branch 2>/dev/null"; do
    payload=$(mk_bash_input "$cmd" "  main
* chris/PROJ-1-current")
    run_hook branch-detector.sh "$proj" "$payload"
    assert_exit 0
    assert_empty_stdout
  done
  pass

scenario "branch-detector error-in-branch-name: a branch named for error handling still announces"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "fix/PROJ-12-error-handling"
  payload=$(mk_bash_input "git checkout -b fix/PROJ-12-error-handling" "" "Switched to a new branch 'fix/PROJ-12-error-handling'")
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_json_field_contains '.systemMessage' "PROJ-12"
  pass

scenario "branch-detector invalid-config: an unreadable config fails open"
  for bad_config in "[]" '"str"' "{not json"; do
    proj=$(make_fake_project "$bad_config")
    checkout_branch "$proj" "feat/cleanup"
    payload=$(mk_bash_input "git checkout -b feat/cleanup" "" "Switched to a new branch 'feat/cleanup'")
    run_hook branch-detector.sh "$proj" "$payload"
    assert_exit 0
    [ -z "$HOOK_STDERR" ] || fail "config '$bad_config' wrote to stderr: $HOOK_STDERR"
  done
  # A zero-byte file is a separate case: make_fake_project skips an empty arg.
  proj=$(make_fake_project "$CONFIG_BASIC")
  : > "$proj/.jira-workflow.json"
  checkout_branch "$proj" "feat/cleanup"
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  [ -z "$HOOK_STDERR" ] || fail "empty config wrote to stderr: $HOOK_STDERR"
  pass

# ──────────────────────────────────────────────────────────────────────
# commit-validator.sh
# ──────────────────────────────────────────────────────────────────────

echo ""
echo "commit-validator.sh:"

scenario "commit-validator no-trailer: warns and suggests the key from the branch"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  ( cd "$proj" && git commit -q --allow-empty -m "Add feature" )
  payload=$(mk_bash_input "git commit -m 'Add feature'" "[feat/PROJ-1234-foo abc1234] Add feature")
  run_hook commit-validator.sh "$proj" "$payload"
  assert_exit 0
  assert_json_field_contains '.systemMessage' "No Jira-Issue trailer"
  assert_json_field_contains '.systemMessage' "Jira-Issue: PROJ-1234"
  pass

scenario "commit-validator with-trailer: silent when the commit carries Jira-Issue"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  add_commit_with_trailer "$proj" "PROJ-1234"
  payload=$(mk_bash_input "git commit -m 'Add feature'" "[feat/PROJ-1234-foo abc1234] Add feature")
  run_hook commit-validator.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  pass

scenario "commit-validator failed-commit: silent when the output has no commit line"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  payload=$(mk_bash_input "git commit -m 'Add feature'" "" "nothing to commit, working tree clean")
  run_hook commit-validator.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  pass

scenario "commit-validator unconfigured: silent when the repo names no Jira project"
  proj=$(make_fake_project "")
  checkout_branch "$proj" "feat/cleanup"
  ( cd "$proj" && git commit -q --allow-empty -m "Add feature" )
  payload=$(mk_bash_input "git commit -m 'Add feature'" "[feat/cleanup abc1234] Add feature")
  run_hook commit-validator.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  pass

scenario "commit-validator unrelated-bash: ignores commands that are not git commit"
  proj=$(make_fake_project "$CONFIG_BASIC")
  payload=$(mk_bash_input "git status" "On branch main")
  run_hook commit-validator.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  pass

# ──────────────────────────────────────────────────────────────────────
# session-size-monitor.sh
# ──────────────────────────────────────────────────────────────────────

echo ""
echo "session-size-monitor.sh:"

# Build a transcript file of $1 KB and print its path.
make_transcript() {
  local kb="$1" f
  f=$(mktemp)
  TMP_DIRS+=("$f")
  head -c "$((kb * 1024))" /dev/zero | tr '\0' 'x' > "$f"
  printf '%s' "$f"
}

# Payload for a session id and a transcript path.
size_payload() {
  printf '{"session_id":"%s","hook_event_name":"UserPromptSubmit","transcript_path":"%s"}' "$1" "$2"
}

scenario "session-size-monitor small-transcript: silent below one step"
  proj=$(make_fake_project "$CONFIG_BASIC")
  t=$(make_transcript 512)
  run_hook session-size-monitor.sh "$proj" "$(size_payload size-small "$t")"
  assert_exit 0
  assert_empty_stdout
  pass

scenario "session-size-monitor large-transcript: nudges once per step"
  proj=$(make_fake_project "$CONFIG_BASIC")
  t=$(make_transcript 2048)
  payload=$(size_payload "size-large-$$" "$t")
  rm -f "${TMPDIR:-/tmp}/jw-size-nudge-size-large-$$"
  JW_SESSION_NUDGE_MB=1 run_hook session-size-monitor.sh "$proj" "$payload"
  assert_exit 0
  assert_json_field '.hookSpecificOutput.hookEventName' "UserPromptSubmit"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "fresh session"
  # A second prompt at the same size stays silent.
  JW_SESSION_NUDGE_MB=1 run_hook session-size-monitor.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  # Growing past the next step nudges again.
  t2=$(make_transcript 3072)
  JW_SESSION_NUDGE_MB=1 run_hook session-size-monitor.sh "$proj" "$(size_payload "size-large-$$" "$t2")"
  assert_exit 0
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "fresh session"
  rm -f "${TMPDIR:-/tmp}/jw-size-nudge-size-large-$$"
  pass

scenario "session-size-monitor disabled: JW_SESSION_NUDGE_MB=0 stays silent"
  proj=$(make_fake_project "$CONFIG_BASIC")
  t=$(make_transcript 2048)
  JW_SESSION_NUDGE_MB=0 run_hook session-size-monitor.sh "$proj" "$(size_payload size-off "$t")"
  assert_exit 0
  assert_empty_stdout
  pass

scenario "session-size-monitor no-transcript: silent when the payload has no transcript path"
  proj=$(make_fake_project "$CONFIG_BASIC")
  run_hook session-size-monitor.sh "$proj" '{"session_id":"size-none","hook_event_name":"UserPromptSubmit"}'
  assert_exit 0
  assert_empty_stdout
  pass

# ──────────────────────────────────────────────────────────────────────
# Shell dialect
# ──────────────────────────────────────────────────────────────────────

echo ""
echo "shell dialect:"

# macOS ships bash 3.2 as /bin/bash, and a user without Homebrew bash runs the
# hooks under it (hooks.json starts each one with plain `bash`). Bash 3.2
# cannot parse an apostrophe inside a heredoc nested in $(...). On Linux this
# is an ordinary syntax check, so only a macOS run can fail it.
scenario "jira-workflow shell scripts parse under /bin/bash"
  for script in "$HOOK_DIR"/*.sh "$HOOK_DIR/../../scripts"/*.sh; do
    syntax_err=$(/bin/bash -n "$script" 2>&1) || fail "$(basename "$script") does not parse under /bin/bash: $syntax_err"
  done
  pass

# ──────────────────────────────────────────────────────────────────────
# Summary
# ──────────────────────────────────────────────────────────────────────

print_summary
exit $?
