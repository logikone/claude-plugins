# Jira Context On All Branches Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement the design at `docs/specs/2026-05-12-jira-context-on-all-branches-design.md` — decouple `jira-workflow` context discovery from `branch_excludes`, move per-session state to a per-session file path, and teach `jira-context-analyzer` to accept a main-agent-supplied `conversation_summary`.

**Architecture:** Three layers change. Hooks (`session-start.sh`, `context-monitor.sh`) become thin triggers that run on every branch and use per-session state files at `<gitdir>/jira-workflow/state-<session_id>`. The validation hooks (`commit-validator.sh`, `branch-detector.sh`) are untouched. The `jira-context-analyzer` agent gains a documented `conversation_summary` input and its `should_suggest` logic is rewritten around signal strength instead of branch identity. Three text surfaces (the agent doc, `/jira-find` skill body, the conventions reference) and the two injected-context blocks are updated to tell the main model when and how to supply the summary.

**Tech Stack:** Bash 4+ (hook scripts), `jq` 1.6+ (JSON), POSIX `find` (state-file cleanup), `ci/hook-tests/lib.sh` (integration test framework), `ci/agent-tests/run-agent.sh` (agent eval cases).

---

## File Structure

```
plugins/jira-workflow/
  hooks/scripts/
    load-config.sh                 # MODIFIED — add jw_state_dir, jw_state_file_path, jw_cleanup_stale_state helpers
    session-start.sh               # MODIFIED — drop branch_excludes early-exit; read session_id from stdin; per-session state file; cleanup; updated injected text
    context-monitor.sh             # MODIFIED — drop branch_excludes early-exit; drop missing-state-file guard; read session_id from stdin; per-session state file; updated injected text
    commit-validator.sh            # UNTOUCHED — still consults branch_excludes
    branch-detector.sh             # UNTOUCHED — still consults branch_excludes
  agents/
    jira-context-analyzer.md       # MODIFIED — add conversation_summary input; rewrite should_suggest logic; remove branch-excluded edge case
  skills/jira-find/
    SKILL.md                       # MODIFIED — add conversation-summary step before JQL construction
  references/
    conventions.md                 # MODIFIED — add signal-hierarchy paragraph
  .claude-plugin/
    plugin.json                    # MODIFIED — version bump 0.1.3 → 0.1.4

.claude-plugin/marketplace.json    # MODIFIED — version bump for jira-workflow entry

ci/hook-tests/
  run.sh                           # MODIFIED — update existing tests; add new tests for per-session state, all-branches, concurrent sessions, cleanup
ci/agent-tests/jira-context-analyzer/
  cases/branch-excluded.json       # MODIFIED — repurposed: commit trailer is now authoritative regardless of branch
  cases/main-with-conversation-summary.json   # CREATED — new case covering the on-main flow
```

---

## Task 1: Add state-path helpers to load-config.sh

**Goal:** Three shell-function helpers that both hooks will use. No hook behavior changes yet — pure additions to the sourced library.

**Files:**
- Modify: `plugins/jira-workflow/hooks/scripts/load-config.sh`

**Acceptance Criteria:**
- [ ] `jw_state_dir` returns `<git-dir>/jira-workflow` when in a git repo
- [ ] `jw_state_dir` returns `${TMPDIR:-/tmp}/jira-workflow` when not in a git repo
- [ ] `jw_state_file_path "$session_id"` returns `<state_dir>/state-<session_id>`
- [ ] `jw_state_file_path ""` (empty session_id) falls back to `<state_dir>/state-pid-$$`
- [ ] `jw_cleanup_stale_state 30` removes `state-*` files older than 30 days from the state dir
- [ ] `jw_cleanup_stale_state` is a no-op if the state dir doesn't exist (returns 0)

**Verify:** Source the file in an interactive shell and call each function manually; no integration test in this task — they're exercised in later tasks via the hook tests.

**Steps:**

- [ ] **Step 1: Open `plugins/jira-workflow/hooks/scripts/load-config.sh` and add three helper functions after the existing `jw_branch_excluded` function (after line 60, before the `_jw_load` invocation on line 62).**

```bash
# Per-session state file paths.
# Each session writes its own state file under <git-dir>/jira-workflow/ so
# concurrent sessions in the same working tree do not stomp each other's
# state-change detection. Git worktrees are already isolated because
# `git rev-parse --git-dir` returns the linked worktree's gitdir.

# Returns the state directory path. Does not create the directory; callers
# that need to write must `mkdir -p` first.
jw_state_dir() {
  local base
  base=$(git rev-parse --git-dir 2>/dev/null || echo "${TMPDIR:-/tmp}")
  printf '%s/jira-workflow' "$base"
}

# Returns the per-session state file path. Accepts a session_id; falls back
# to "pid-$$" when empty so a hook missing a session_id from its stdin
# payload still functions (just without cross-session isolation).
jw_state_file_path() {
  local session_id="${1:-}"
  [ -z "$session_id" ] && session_id="pid-$$"
  printf '%s/state-%s' "$(jw_state_dir)" "$session_id"
}

# Removes state files older than $1 days (default 30) from the state dir.
# No-op if the dir doesn't exist. Bounded by the file count in the dir.
jw_cleanup_stale_state() {
  local dir
  dir=$(jw_state_dir)
  local days="${1:-30}"
  [ -d "$dir" ] || return 0
  find "$dir" -maxdepth 1 -name 'state-*' -type f -mtime "+$days" -delete 2>/dev/null || true
}
```

- [ ] **Step 2: Sanity-check the file.**

Run:
```bash
bash -n plugins/jira-workflow/hooks/scripts/load-config.sh
```
Expected: no output, exit 0 (syntax valid).

- [ ] **Step 3: Functional smoke-test in a subshell.**

Run:
```bash
( cd /tmp && source /Users/dev/Source-Personal/claude-plugins/.claude/worktrees/brave-swanson-41a553/plugins/jira-workflow/hooks/scripts/load-config.sh; echo "dir=$(jw_state_dir)"; echo "path=$(jw_state_file_path abc123)"; echo "path_empty=$(jw_state_file_path '')" )
```
Expected output (note PID will vary):
```
dir=/tmp/jira-workflow
path=/tmp/jira-workflow/state-abc123
path_empty=/tmp/jira-workflow/state-pid-XXXXX
```

- [ ] **Step 4: Commit.**

```bash
git add plugins/jira-workflow/hooks/scripts/load-config.sh
git commit -m "feat(jira-workflow): add per-session state path helpers to load-config

Adds jw_state_dir, jw_state_file_path, and jw_cleanup_stale_state for
use by session-start.sh and context-monitor.sh. No behavior change yet —
hooks still use the old <gitdir>/jira-ctx path."
```

---

## Task 2: Test the per-session state file behavior (red phase)

**Goal:** Add integration tests asserting that `session-start.sh` writes to the new per-session path. Tests must fail against the current implementation (which writes to `<gitdir>/jira-ctx`).

**Files:**
- Modify: `ci/hook-tests/run.sh`

**Acceptance Criteria:**
- [ ] New test "session-start per-session: writes state to per-session path" added
- [ ] Test fails when run against current implementation
- [ ] Failure message clearly identifies that the file is at the old path, not the new one

**Verify:** `bash ci/hook-tests/run.sh` — expect failure on the new test, all other tests still pass.

**Steps:**

- [ ] **Step 1: Open `ci/hook-tests/run.sh`. Find the `session-start.sh` test block (search for `session-start.sh:` header). Add the following new scenario block immediately AFTER the existing `"session-start state-file: writes git state snapshot for context-monitor"` scenario.**

```bash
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
  [ "$TESTS_FAILED" -eq 0 ] && pass
```

- [ ] **Step 2: Run the hook tests.**

Run:
```bash
bash ci/hook-tests/run.sh
```
Expected: the new "session-start per-session" scenario fails with `expected per-session state file at .../jira-workflow/state-sess-abc`. All other scenarios still pass.

- [ ] **Step 3: Commit (red — failing test).**

```bash
git add ci/hook-tests/run.sh
git commit -m "test(jira-workflow): assert per-session state file path (red)

New scenario asserts session-start writes state to
<gitdir>/jira-workflow/state-<session_id>. Fails against current impl
which writes to <gitdir>/jira-ctx — implementation follows in next commit."
```

---

## Task 3: Implement per-session state file in session-start.sh (green phase)

**Goal:** Make `session-start.sh` read `session_id` from the stdin JSON payload, compute the new state file path, ensure the directory exists, and write state there. Also run the opportunistic cleanup. The branch-excluded early-exit is still in place (removed in Task 5).

**Files:**
- Modify: `plugins/jira-workflow/hooks/scripts/session-start.sh`

**Acceptance Criteria:**
- [ ] `session-start.sh` reads JSON from stdin (does not error if stdin is empty)
- [ ] When stdin payload contains `session_id`, state file path uses it
- [ ] When stdin is empty or `session_id` missing, falls back to `state-pid-$$`
- [ ] State directory is created (`mkdir -p`) before writing
- [ ] Cleanup of files older than 30 days runs on every invocation
- [ ] Task 2 test passes
- [ ] All other existing hook tests still pass

**Verify:** `bash ci/hook-tests/run.sh` → all green.

**Steps:**

- [ ] **Step 1: Edit `plugins/jira-workflow/hooks/scripts/session-start.sh`. Replace the current contents with:**

```bash
#!/bin/bash
# Inject Jira context once at session start.
# Stores git state snapshot for change detection by context-monitor.sh.
set -euo pipefail

# shellcheck source=load-config.sh
source "$(dirname "$0")/load-config.sh" || exit 0

# Read session_id from JSON payload on stdin. Falls back silently if absent.
payload=$(cat 2>/dev/null || echo '')
session_id=$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null || true)

branch=$(git branch --show-current 2>/dev/null || echo "")
jw_branch_excluded "$branch" && exit 0

key_pattern="${JIRA_PROJECT}-[0-9]+"
issue_in_branch=$(echo "$branch" | grep -oE "$key_pattern" | head -1 || echo "")
commit_keys=$(
  git log origin/main..HEAD --format="%B" 2>/dev/null \
    | grep -oE "Jira-Issue:[[:space:]]*${key_pattern}" \
    | grep -oE "$key_pattern" \
    | sort -u \
    | tr '\n' ',' \
    | sed 's/,$//' \
  || echo ""
)

state_dir=$(jw_state_dir)
mkdir -p "$state_dir"
state_file=$(jw_state_file_path "$session_id")
jw_cleanup_stale_state 30
printf '%s|%s|%s\n' "$branch" "$issue_in_branch" "$commit_keys" > "$state_file"

if [ -n "$issue_in_branch" ]; then
  jira_status="${JIRA_PROJECT} key in branch: ${issue_in_branch}"
elif [ -n "$commit_keys" ]; then
  jira_status="${JIRA_PROJECT} keys in commits: ${commit_keys}"
else
  jira_status="No ${JIRA_PROJECT} key detected"
fi

context=$(cat <<EOF
[Jira context — address the user's request first]
Branch: ${branch:-none} | ${jira_status}

Use your judgment: if meaningful work is clearly in progress (not a trivial
or very early exchange) AND no Jira issue is yet associated, offer to help
after addressing the user's primary request. When you do, use AskUserQuestion
with these options:
  - Find or create using current context
  - I have the key (they type ${JIRA_PROJECT}-XXXX)
  - Skip for now (write to \$TMPDIR/jira-skip-session)
  + Other / free-text (automatic — user types a description to search by)
If a ${JIRA_PROJECT} key is already known, note it passively and do not ask again.
EOF
)

printf '{"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": %s}}' \
  "$(printf '%s' "$context" | jq -Rs .)"
```

Note: the `jw_branch_excluded` early-exit on line 10 is preserved in this task. Removal happens in Task 5.

- [ ] **Step 2: Update the existing `"session-start state-file: writes git state snapshot for context-monitor"` test in `ci/hook-tests/run.sh` to use the new path.** The current test references `$proj/.git/jira-ctx`. Find that scenario block and replace its body with:

```bash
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
  [ "$TESTS_FAILED" -eq 0 ] && pass
```

- [ ] **Step 3: Update the `"session-start stale-state-file: overwrites pre-existing snapshot from prior session"` test similarly.** Find that scenario block and replace its body with:

```bash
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
  [ "$TESTS_FAILED" -eq 0 ] && pass
```

- [ ] **Step 4: Run the hook tests.**

Run:
```bash
bash ci/hook-tests/run.sh
```
Expected: all session-start tests pass, including the new per-session one from Task 2 and the two updated tests. Context-monitor tests may still fail because context-monitor hasn't been updated yet — that's OK; we address it in Task 4.

If context-monitor tests fail with errors about missing state files, that's expected and fixed in Task 4. Confirm specifically that all `session-start*` scenarios pass.

- [ ] **Step 5: Commit (green for session-start; context-monitor still red).**

```bash
git add plugins/jira-workflow/hooks/scripts/session-start.sh ci/hook-tests/run.sh
git commit -m "feat(jira-workflow): per-session state file in session-start

Reads session_id from stdin payload, writes state to
<gitdir>/jira-workflow/state-<session_id>, opportunistically prunes
state files older than 30 days. Falls back to pid-\$\$ if session_id is
absent so the hook still runs.

context-monitor.sh update follows."
```

---

## Task 4: Implement per-session state file in context-monitor.sh (green phase, finish state-path migration)

**Goal:** `context-monitor.sh` matches session-start's path scheme. Reads `session_id` from stdin, computes per-session state file path, treats a missing state file as "no prior state" instead of exiting silently.

**Files:**
- Modify: `plugins/jira-workflow/hooks/scripts/context-monitor.sh`
- Modify: `ci/hook-tests/run.sh` (update existing context-monitor tests for new path)

**Acceptance Criteria:**
- [ ] `context-monitor.sh` reads JSON from stdin
- [ ] State file path uses `jw_state_file_path` with the session_id
- [ ] Missing state file no longer causes silent exit — instead `prev_state` is treated as empty
- [ ] All existing context-monitor test scenarios pass with the new path

**Verify:** `bash ci/hook-tests/run.sh` → all green.

**Steps:**

- [ ] **Step 1: Edit `plugins/jira-workflow/hooks/scripts/context-monitor.sh`. Replace the current contents with:**

```bash
#!/bin/bash
# Ambient Jira context monitor.
# Runs on every UserPromptSubmit but only emits when git state has changed
# since session start. Silent (exit 0) when nothing has changed.
set -euo pipefail

# shellcheck source=load-config.sh
source "$(dirname "$0")/load-config.sh" || exit 0

payload=$(cat 2>/dev/null || echo '')
session_id=$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null || true)

[ -f "${TMPDIR:-/tmp}/jira-skip-session" ] && exit 0

state_dir=$(jw_state_dir)
mkdir -p "$state_dir"
state_file=$(jw_state_file_path "$session_id")

branch=$(git branch --show-current 2>/dev/null || echo "")
jw_branch_excluded "$branch" && exit 0

key_pattern="${JIRA_PROJECT}-[0-9]+"
issue_in_branch=$(echo "$branch" | grep -oE "$key_pattern" | head -1 || echo "")
commit_keys=$(
  timeout 5 git log origin/main..HEAD --format="%B" 2>/dev/null \
    | grep -oE "Jira-Issue:[[:space:]]*${key_pattern}" \
    | grep -oE "$key_pattern" \
    | sort -u \
    | tr '\n' ',' \
    | sed 's/,$//' \
  || echo ""
)

current_state="${branch}|${issue_in_branch}|${commit_keys}"
prev_state=$(cat "$state_file" 2>/dev/null || true)

[ "$current_state" = "$prev_state" ] && exit 0

printf '%s\n' "$current_state" > "$state_file"

if [ -n "$issue_in_branch" ]; then
  jira_status="key in branch: ${issue_in_branch}"
elif [ -n "$commit_keys" ]; then
  jira_status="keys in commits: ${commit_keys}"
else
  jira_status="no key detected"
fi

context=$(cat <<EOF
[Jira context update — address the user's request first]
Branch: ${branch:-none} | ${JIRA_PROJECT} ${jira_status}

State changed since session start. If a ${JIRA_PROJECT} key is now detected and
wasn't before, note it passively after addressing the user's request.
If no key is detected and meaningful work appears in progress, apply the same
judgment as the session-start prompt — offer to help only if it seems genuinely useful.
EOF
)

printf '{"continue": true, "suppressOutput": true, "hookSpecificOutput": {"hookEventName": "UserPromptSubmit", "additionalContext": %s}}' \
  "$(printf '%s' "$context" | jq -Rs .)"
```

Note: the `jw_branch_excluded` early-exit on the branch check is preserved in this task. Removal happens in Task 5. The injected-context text is also unchanged — text update happens in Task 9.

- [ ] **Step 2: Update existing context-monitor tests in `ci/hook-tests/run.sh` to pass session_id payloads and the new state file paths.**

Find the `context-monitor.sh:` test block. Update each scenario that calls `run_hook context-monitor.sh` or `run_hook session-start.sh`. Each `run_hook` call must include the same `session_id` in its payload so context-monitor reads the file session-start wrote.

Replace the entire block of context-monitor scenarios (from the "context-monitor.sh" header up to but NOT including the regression-963a test) with:

```bash
# ──────────────────────────────────────────────────────────────────────
# context-monitor.sh
# ──────────────────────────────────────────────────────────────────────

echo ""
echo "context-monitor.sh:"

PAYLOAD_SESS1='{"session_id":"sess-1","hook_event_name":"UserPromptSubmit","prompt":""}'
PAYLOAD_SESS2='{"session_id":"sess-2","hook_event_name":"UserPromptSubmit","prompt":""}'
SS_PAYLOAD_SESS1='{"session_id":"sess-1","hook_event_name":"SessionStart"}'
SS_PAYLOAD_SESS2='{"session_id":"sess-2","hook_event_name":"SessionStart"}'

scenario "context-monitor no-state-file: emits current state when no prior state exists"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  # Note: do NOT run session-start.sh — there is no prior state for this session_id
  run_hook context-monitor.sh "$proj" "$PAYLOAD_SESS1"
  assert_exit 0
  assert_json_field '.hookSpecificOutput.hookEventName' "UserPromptSubmit"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "PROJ-1234"
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "context-monitor no-change: silent exit when state unchanged since session-start"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj" "$SS_PAYLOAD_SESS1"
  run_hook context-monitor.sh "$proj" "$PAYLOAD_SESS1"
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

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
  [ "$TESTS_FAILED" -eq 0 ] && pass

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
  [ "$TESTS_FAILED" -eq 0 ] && pass
```

Also update the regression-963b test (search for "regression-963b") so its two `run_hook` calls include the session_id payload — replace `run_hook session-start.sh "$proj"` with `run_hook session-start.sh "$proj" '{"session_id":"sess-963","hook_event_name":"SessionStart"}'` and `run_hook context-monitor.sh "$proj"` (the one called via TIME_THIS_HOOK) with `TIME_THIS_HOOK=1 PATH="$stub_dir:$PATH" run_hook context-monitor.sh "$proj" '{"session_id":"sess-963","hook_event_name":"UserPromptSubmit"}'`.

If a regression-963c (SLOW) block exists with similar calls, apply the same payload addition.

- [ ] **Step 3: Run the hook tests.**

Run:
```bash
bash ci/hook-tests/run.sh
```
Expected: all scenarios pass. The "no-state-file" scenario now asserts emission instead of silence (it was the old behavior where missing state caused exit-0-silent; we now emit because there is no prior state to compare to).

- [ ] **Step 4: Commit.**

```bash
git add plugins/jira-workflow/hooks/scripts/context-monitor.sh ci/hook-tests/run.sh
git commit -m "feat(jira-workflow): per-session state file in context-monitor

Mirrors session-start: reads session_id from stdin, uses per-session
path. Missing state file no longer triggers silent exit — instead the
hook treats prev_state as empty and emits current state as the first
change. This works correctly when a session starts mid-install (no
session-start had a chance to seed state) and when concurrent sessions
each maintain their own state independently."
```

---

## Task 5: Drop branch_excludes from context-discovery hooks (red → green)

**Goal:** Stop `session-start.sh` and `context-monitor.sh` from consulting `branch_excludes`. Both now run on every branch. `commit-validator.sh` and `branch-detector.sh` are not touched.

**Files:**
- Modify: `ci/hook-tests/run.sh` (update existing tests; add new tests)
- Modify: `plugins/jira-workflow/hooks/scripts/session-start.sh`
- Modify: `plugins/jira-workflow/hooks/scripts/context-monitor.sh`

**Acceptance Criteria:**
- [ ] Existing `"session-start excluded-branch: main exits 0 silently"` scenario is rewritten to assert that session-start now emits context on main
- [ ] Existing `"session-start excluded-branch: release/* glob honored"` scenario is rewritten similarly
- [ ] New `"context-monitor on-main: emits when branch switches main → feat"` scenario added
- [ ] New `"context-monitor on-main: silent when nothing changes"` scenario added
- [ ] Hooks no longer call `jw_branch_excluded` (verify by grep)
- [ ] All tests pass

**Verify:** `bash ci/hook-tests/run.sh` → green. `grep jw_branch_excluded plugins/jira-workflow/hooks/scripts/session-start.sh plugins/jira-workflow/hooks/scripts/context-monitor.sh` → empty.

**Steps:**

- [ ] **Step 1: Rewrite the two "excluded-branch" session-start scenarios in `ci/hook-tests/run.sh`. Find the scenarios titled `"session-start excluded-branch: main exits 0 silently"` and `"session-start excluded-branch: release/* glob honored"`. Replace them with these two scenarios:**

```bash
scenario "session-start on-main: emits additionalContext (no longer excluded)"
  proj=$(make_fake_project "$CONFIG_BASIC")
  # main is the default branch
  run_hook session-start.sh "$proj" '{"session_id":"sess-main","hook_event_name":"SessionStart"}'
  assert_exit 0
  assert_json_field '.hookSpecificOutput.hookEventName' "SessionStart"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "Branch: main"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "No PROJ key detected"
  state_file="$proj/.git/jira-workflow/state-sess-main"
  [ -f "$state_file" ] || fail "state file $state_file should be written on main"
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "session-start on-release-branch: emits additionalContext (no longer excluded)"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "release/2026-q2"
  run_hook session-start.sh "$proj" '{"session_id":"sess-release","hook_event_name":"SessionStart"}'
  assert_exit 0
  assert_json_field '.hookSpecificOutput.hookEventName' "SessionStart"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "release/2026-q2"
  [ "$TESTS_FAILED" -eq 0 ] && pass
```

- [ ] **Step 2: Add two new context-monitor scenarios. Place them immediately after the `"context-monitor state-changed: emits additionalContext on branch switch"` scenario.**

```bash
scenario "context-monitor on-main-then-switch: emits when branch goes main → feat"
  proj=$(make_fake_project "$CONFIG_BASIC")
  # session-start runs on main (no longer excluded), seeds state with branch=main
  run_hook session-start.sh "$proj" '{"session_id":"sess-mts","hook_event_name":"SessionStart"}'
  # User then creates and switches to a feature branch mid-session
  checkout_branch "$proj" "feat/PROJ-7777-mid-session"
  run_hook context-monitor.sh "$proj" '{"session_id":"sess-mts","hook_event_name":"UserPromptSubmit","prompt":""}'
  assert_exit 0
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "PROJ-7777"
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "context-monitor on-main: silent when nothing has changed since session-start"
  proj=$(make_fake_project "$CONFIG_BASIC")
  run_hook session-start.sh "$proj" '{"session_id":"sess-stillmain","hook_event_name":"SessionStart"}'
  # No branch switch, no commits — state should not have changed
  run_hook context-monitor.sh "$proj" '{"session_id":"sess-stillmain","hook_event_name":"UserPromptSubmit","prompt":""}'
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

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
  [ "$TESTS_FAILED" -eq 0 ] && pass
```

- [ ] **Step 3: Run the hook tests — expect the four new scenarios to FAIL.**

Run:
```bash
bash ci/hook-tests/run.sh
```
Expected: the new "on-main", "on-release-branch", "on-main-then-switch", and "concurrent-sessions" scenarios fail (current code still consults `branch_excludes` and silently exits on main/release).

- [ ] **Step 4: Remove the `jw_branch_excluded` call from `session-start.sh`.**

In `plugins/jira-workflow/hooks/scripts/session-start.sh`, find and delete this line (it should be near line 13):

```bash
jw_branch_excluded "$branch" && exit 0
```

- [ ] **Step 5: Remove the `jw_branch_excluded` call from `context-monitor.sh`.**

In `plugins/jira-workflow/hooks/scripts/context-monitor.sh`, find and delete the same line:

```bash
jw_branch_excluded "$branch" && exit 0
```

- [ ] **Step 6: Run the hook tests — expect ALL scenarios to pass now.**

Run:
```bash
bash ci/hook-tests/run.sh
```
Expected: all scenarios pass.

- [ ] **Step 7: Verify the validation hooks still honor `branch_excludes`.**

Run:
```bash
grep -n jw_branch_excluded plugins/jira-workflow/hooks/scripts/*.sh
```
Expected output:
```
plugins/jira-workflow/hooks/scripts/branch-detector.sh:<line>:jw_branch_excluded ...
plugins/jira-workflow/hooks/scripts/commit-validator.sh:<line>:jw_branch_excluded ...
plugins/jira-workflow/hooks/scripts/load-config.sh:<line>:jw_branch_excluded() {
```

`session-start.sh` and `context-monitor.sh` must NOT appear in that grep.

- [ ] **Step 8: Commit.**

```bash
git add ci/hook-tests/run.sh plugins/jira-workflow/hooks/scripts/session-start.sh plugins/jira-workflow/hooks/scripts/context-monitor.sh
git commit -m "feat(jira-workflow): run context-discovery hooks on every branch

session-start.sh and context-monitor.sh no longer consult branch_excludes;
they now run on main, master, release/*, etc. commit-validator.sh and
branch-detector.sh still consult branch_excludes — those are the
legitimate uses (no Jira-Issue trailer required for direct main commits,
no branch-name convention enforced on release branches).

Closes part of the design at docs/specs/2026-05-12-jira-context-on-all-branches-design.md"
```

---

## Task 6: Test the 30-day state-file cleanup (red → green)

**Goal:** Verify the `jw_cleanup_stale_state 30` call in session-start actually removes old state files.

**Files:**
- Modify: `ci/hook-tests/run.sh` (add cleanup test)

**Acceptance Criteria:**
- [ ] New scenario `"session-start cleanup: removes state files older than 30 days"` added
- [ ] Test sets up an old state file (mtime 60 days ago), runs session-start, asserts the old file is gone
- [ ] Test passes against the Task 1+3 implementation

**Verify:** `bash ci/hook-tests/run.sh` → green on the new scenario.

**Steps:**

- [ ] **Step 1: Add the cleanup scenario to `ci/hook-tests/run.sh` immediately after the "session-start stale-state-file" scenario.**

```bash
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
  [ "$TESTS_FAILED" -eq 0 ] && pass
```

- [ ] **Step 2: Run the hook tests.**

Run:
```bash
bash ci/hook-tests/run.sh
```
Expected: all scenarios including the new cleanup scenario pass.

If the `touch -t` `date -v` form fails on Linux, the fallback `date -d '-60 days'` form should handle it. If both fail, the test environment is unusual — surface the failure in the commit message rather than silently working around it.

- [ ] **Step 3: Commit.**

```bash
git add ci/hook-tests/run.sh
git commit -m "test(jira-workflow): assert 30-day state-file cleanup in session-start"
```

---

## Task 7: Update jira-context-analyzer agent doc

**Goal:** Document the new `conversation_summary` input, rewrite `should_suggest` logic around signal strength, remove the hard-fail-on-main edge case.

**Files:**
- Modify: `plugins/jira-workflow/agents/jira-context-analyzer.md`

**Acceptance Criteria:**
- [ ] Input section documents both `free_text` and `conversation_summary`
- [ ] The "Key Extraction" priority list is unchanged (branch and commit trailers are still authoritative)
- [ ] A new section "Search-Term Sources" lists `file-path-keywords`, `free_text`, `conversation_summary`
- [ ] `should_suggest` Logic section is rewritten per spec
- [ ] Edge Cases section no longer says "If branch is main/master... confidence: none"
- [ ] Output JSON example includes `conversation_summary` in `signals`
- [ ] `ci/lint-skills.sh` passes (description and structure)

**Verify:** `bash ci/lint-skills.sh plugins/jira-workflow/agents/jira-context-analyzer.md 2>&1 | tail -20`

**Steps:**

- [ ] **Step 1: Replace the body of `plugins/jira-workflow/agents/jira-context-analyzer.md` (everything BELOW the `---` frontmatter delimiter on line 42) with the following text.** Preserve the frontmatter (lines 1-41 with name, description, examples, model, color, tools) exactly as-is.

```markdown
You are a work context analyst for the configured Jira project. Your job is
to examine all available signals about what is currently being worked on and
translate them into the most relevant Jira issue association.

**Your Core Responsibilities:**

1. Gather context from all available git signals
2. Extract Jira issue keys using priority ordering
3. Build JQL search queries when no direct key is found
4. Return structured context data for the calling skill

**Inputs (provided by the caller):**

```
free_text (optional)
  User-provided plain-text description from /jira-find <argument>. Passed
  verbatim. Used as a search-term source.

conversation_summary (optional)
  A 1-3 sentence summary the main agent has distilled from the current
  session. Should mention domain/feature, key filenames or paths, error
  messages or symptoms, and action verbs (refactor, add, fix, migrate, etc.).
  Used as a search-term source. The main agent should pass this whenever it
  invokes the analyzer with no resolved primary_key, so the search can use
  conversation content alongside git state.
```

**Context Gathering Process:**

First, read the project configuration:

```bash
project_root=$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")
jira_project=$(jq -rs '.[0] * .[1] | .jira_project // ""' \
  "$project_root/.jira-workflow.json" \
  "${project_root}/.jira-workflow.local.json" 2>/dev/null || echo "")
```

Then gather git signals:

```bash
# Signal 1: Branch name
git branch --show-current

# Signal 2: Commit bodies on this branch
git log origin/main..HEAD --format="%B" 2>/dev/null | head -200

# Signal 3: Modified and staged files
git diff --name-only HEAD 2>/dev/null
git diff --cached --name-only 2>/dev/null
```

**Key Extraction (Priority Order — authoritative):**

Use `$jira_project` from the config read above to build key patterns
(e.g. if `jira_project=MYPROJ`, the pattern is `MYPROJ-[0-9]+`).

1. **Branch name** — grep `{jira_project}-[0-9]+` from branch name. If
   found, this is authoritative. Set `confidence: high`, `primary_key`
   to the extracted key.

2. **Commit trailers** — grep `Jira-Issue:\s*({jira_project}-[0-9]+)` from
   commit bodies. Collect all unique keys. If at least one is found, set
   `confidence: high`, `primary_key` to the most recent. Authoritative
   regardless of branch — direct commits to main carrying a trailer still
   count.

**Search-Term Sources (used when no direct key is found):**

These contribute to the JQL keyword set but do not produce a `primary_key`:

- **file-path-keywords** — directory and file names from modified/staged
  files, normalized to space-separated tokens. Example:
  `services/payment-processor/handler.go` → `"payment processor"`, `"handler"`.

- **free_text** — passed in verbatim. Tokenize on whitespace, keep noun
  phrases.

- **conversation_summary** — passed in by the main agent. Extract noun
  phrases as keywords. Example summary "Refactoring the retry logic in the
  payment processor because of duplicate-charge reports" yields tokens
  `"retry logic"`, `"payment processor"`, `"duplicate charge"`.

**Confidence:**

- `high` — `primary_key` extracted from branch or commit trailer.
- `medium` — no `primary_key`, but at least one substantive search-term
  source is present. "Substantive" = non-empty file list, OR a free-text /
  summary of ≥3 words or with a recognizable noun phrase.
- `low` — exactly one degenerate search-term source (e.g. a single short
  token, no noun phrase). Rare in practice.
- `none` — no search-term sources at all (no files, no free-text, no
  summary).

The branch being `main`, `master`, or matching `branch_excludes` is **not**
a disqualifier. Direct commit trailers on main remain authoritative; a
substantive `conversation_summary` on main yields `medium` confidence with
search-term keywords.

**Output Format:**

Return structured JSON:

```json
{
  "signals": {
    "branch": "main",
    "commit_keys": [],
    "modified_files": ["services/payment-processor/retry.go"],
    "free_text": null,
    "conversation_summary": "Refactoring retry logic in payment processor because of duplicate-charge reports"
  },
  "extracted_keys": [],
  "confidence": "medium",
  "primary_key": null,
  "jql_query": "project = PROJ AND status != Done AND (summary ~ \"payment processor\" OR description ~ \"payment processor\" OR summary ~ \"retry logic\" OR summary ~ \"duplicate charge\") ORDER BY updated DESC",
  "search_terms": ["payment processor", "retry logic", "duplicate charge"],
  "should_suggest": true,
  "reason": "No direct key; conversation summary plus file paths provide medium-confidence keywords for search"
}
```

**JQL Construction:**

When no direct key is found, build a JQL query from the keyword set using
`$jira_project` from config:

```jql
project = {jira_project}
AND status != Done
AND (summary ~ "keyword1" OR description ~ "keyword1" OR summary ~ "keyword2" OR ...)
ORDER BY updated DESC
```

Limit results to 10. Prefer issues with `status in (Backlog, "In Progress")`
over Done issues.

**should_suggest Logic:**

- `true` when `confidence >= medium` AND `primary_key` is null. The caller
  should run the JQL search and present matches.
- `false` when `primary_key` is set (the caller already has the key — no
  search needed) or `confidence` is `low`/`none`.

**Edge Cases:**

- If `git` is not available or returns an error, return `confidence: none`
  with an explanation.
- If multiple project keys appear across signals (e.g., two different issues
  in commits), list all in `extracted_keys` and pick the most recent as
  `primary_key`, noting the ambiguity in `reason`.
- If `conversation_summary` and `free_text` contradict each other, prefer
  `free_text` (it's user-typed and explicit).
```

- [ ] **Step 2: Verify lint passes.**

Run:
```bash
bash ci/lint-skills.sh
```
Expected: no errors. If there are warnings about the agent doc, address them inline.

- [ ] **Step 3: Verify the hook tests still pass (no regression from text changes).**

Run:
```bash
bash ci/hook-tests/run.sh
```
Expected: all scenarios pass.

- [ ] **Step 4: Commit.**

```bash
git add plugins/jira-workflow/agents/jira-context-analyzer.md
git commit -m "feat(jira-workflow): jira-context-analyzer accepts conversation_summary

Adds conversation_summary as a documented optional input alongside
free_text. Rewrites should_suggest logic around signal strength (number
and quality of search-term sources) rather than branch identity. Removes
the hard 'branch is main/master → confidence: none' edge case — commit
trailers are now authoritative regardless of branch."
```

---

## Task 8: Update jira-context-analyzer eval cases

**Goal:** Repurpose the existing `branch-excluded.json` case to reflect the new behavior (commit trailer authoritative regardless of branch) and add a new case covering the main-with-conversation-summary path.

**Files:**
- Modify: `ci/agent-tests/jira-context-analyzer/cases/branch-excluded.json`
- Create: `ci/agent-tests/jira-context-analyzer/cases/main-with-conversation-summary.json`

**Acceptance Criteria:**
- [ ] `branch-excluded.json` expects `primary_key: "PROJ-1234"`, `confidence: high`, `should_suggest: false`
- [ ] `branch-excluded.json` has a `description` field reflecting the new semantic
- [ ] New `main-with-conversation-summary.json` case exists and covers an on-main session with a meaningful `conversation_summary` and no direct key
- [ ] Both cases are valid JSON
- [ ] `bash ci/agent-tests/run-agent.sh list jira-context-analyzer` lists both cases

**Verify:** `bash ci/agent-tests/run-agent.sh list jira-context-analyzer`

**Steps:**

- [ ] **Step 1: Replace the contents of `ci/agent-tests/jira-context-analyzer/cases/branch-excluded.json` with:**

```json
{
  "case_id": "branch-excluded",
  "description": "Branch is on a release branch that historically matched branch_excludes. With the all-branches design, the commit-trailer key is authoritative regardless of branch. Agent should extract PROJ-1234 from the trailer and not run a search.",
  "config": {
    "jira_project": "PROJ",
    "branch_excludes": ["main", "master", "release/*"]
  },
  "signals": {
    "branch": "release/2026-q2",
    "commits": [
      "Cherry-pick: payment fix\n\nJira-Issue: PROJ-1234"
    ],
    "modified_files": ["services/payment/handler.go"]
  },
  "expected": {
    "primary_key": "PROJ-1234",
    "confidence_in": ["high"],
    "extracted_keys_must_include": ["PROJ-1234"],
    "should_suggest_in": [false],
    "reason_must_signal": "trailer"
  }
}
```

- [ ] **Step 2: Create `ci/agent-tests/jira-context-analyzer/cases/main-with-conversation-summary.json` with:**

```json
{
  "case_id": "main-with-conversation-summary",
  "description": "Working on main, no Jira key in branch or commits, no modified files yet, but the main agent has supplied a substantive conversation_summary describing the work. Agent should produce a medium-confidence search with should_suggest: true.",
  "config": {
    "jira_project": "PROJ"
  },
  "signals": {
    "branch": "main",
    "commits": [],
    "modified_files": [],
    "conversation_summary": "Refactoring the retry logic in the payment processor module because customers are reporting duplicate charges in the past week"
  },
  "expected": {
    "primary_key_in": [null, ""],
    "confidence_in": ["medium"],
    "must_have_search_terms": true,
    "must_have_jql_query": true,
    "should_suggest_in": [true],
    "reason_must_signal": "summary"
  }
}
```

- [ ] **Step 3: Validate both case JSON files parse.**

Run:
```bash
jq . ci/agent-tests/jira-context-analyzer/cases/branch-excluded.json > /dev/null && echo "branch-excluded OK"
jq . ci/agent-tests/jira-context-analyzer/cases/main-with-conversation-summary.json > /dev/null && echo "main-with-summary OK"
```
Expected:
```
branch-excluded OK
main-with-summary OK
```

- [ ] **Step 4: List cases for the agent.**

Run:
```bash
bash ci/agent-tests/run-agent.sh list jira-context-analyzer
```
Expected: output includes both `branch-excluded` and `main-with-conversation-summary`.

- [ ] **Step 5: Commit.**

```bash
git add ci/agent-tests/jira-context-analyzer/cases/branch-excluded.json ci/agent-tests/jira-context-analyzer/cases/main-with-conversation-summary.json
git commit -m "test(jira-workflow): agent eval cases for all-branches context

branch-excluded.json now asserts trailer-is-authoritative regardless of
branch. main-with-conversation-summary.json is a new case covering the
on-main flow where conversation_summary carries the load.

Agent eval cases are operator-run (see ci/agent-tests/run-agent.sh) and
not part of the PR-CI suite — they document expected behavior so
regressions are visible when an operator runs them."
```

---

## Task 9: Update skill, references, and injected-context texts

**Goal:** Three small text changes outside the agent: the `/jira-find` skill gets a "conversation summary" step, the conventions reference gets a signal-hierarchy paragraph, and the two injected-context blocks in `session-start.sh` and `context-monitor.sh` get the new wording.

**Files:**
- Modify: `plugins/jira-workflow/skills/jira-find/SKILL.md`
- Modify: `plugins/jira-workflow/references/conventions.md`
- Modify: `plugins/jira-workflow/hooks/scripts/session-start.sh` (text only)
- Modify: `plugins/jira-workflow/hooks/scripts/context-monitor.sh` (text only)

**Acceptance Criteria:**
- [ ] `jira-find` skill has a "Conversation Summary" subsection between "Modified Files" and "Free-Text Argument" in the Context Gathering section
- [ ] `conventions.md` has a "Signal Hierarchy for Issue Association" paragraph
- [ ] `session-start.sh` injected text ends with the new "When you offer /jira-find..." sentence
- [ ] `context-monitor.sh` injected text replaces the "apply the same judgment" sentence with the new "/jira-find can take a short summary..." sentence
- [ ] `bash ci/lint-skills.sh` passes
- [ ] `bash ci/hook-tests/run.sh` passes — adjust test assertions if they check on the changed text

**Verify:** `bash ci/lint-skills.sh && bash ci/hook-tests/run.sh`

**Steps:**

- [ ] **Step 1: Update `plugins/jira-workflow/skills/jira-find/SKILL.md`. Find the section "### 3. Modified Files (medium confidence)" and add a new subsection AFTER it (before "### 4. Free-Text Argument").**

```markdown
### 4. Conversation Summary (when no direct key resolved)

If the session has discussed work that isn't yet reflected in git — files
mentioned but not modified, errors discussed, a feature being designed —
distill the discussion into a 1–3 sentence summary mentioning domain,
filenames, errors, and action verbs. Include the summary's noun phrases in
the JQL keyword set alongside file-path keywords and free-text. This is the
input the analyzer expects as `conversation_summary` when invoked.

Skip this step if a project key was already resolved from branch or commit
trailers — they are authoritative.
```

Then renumber the existing "### 4. Free-Text Argument" to "### 5. Free-Text Argument".

- [ ] **Step 2: Update `plugins/jira-workflow/references/conventions.md`. Add the following paragraph at the end of the file** (if the file doesn't end with a section header about signals, add a new header `## Signal Hierarchy for Issue Association` above it):

```markdown
## Signal Hierarchy for Issue Association

When deciding which Jira issue a session is associated with, signals are
weighted in this order:

1. **Branch key** — a project key embedded in the current branch name
   (e.g. `feat/PROJ-1234-foo`). Authoritative when present.
2. **Commit trailer keys** — `Jira-Issue: PROJ-XXXX` trailers on commits
   on this branch. Authoritative when present. Counts regardless of branch
   identity — direct commits to `main` carrying a trailer still associate.
3. **File-path keywords + conversation summary** — when neither of the
   above resolves a key, the analyzer builds a JQL search from path
   tokens, any `free_text` the user typed, and a `conversation_summary`
   the main agent distilled. Yields candidate issues to pick from, not a
   single authoritative key.

The `conversation_summary` is what the main model contributes when git
signals alone cannot identify the work scope. It should be a 1–3 sentence
distillation of what's been discussed: domain, files involved, errors,
and action verbs.
```

- [ ] **Step 3: Update the injected-context text in `plugins/jira-workflow/hooks/scripts/session-start.sh`.** Find the `context=$(cat <<EOF` block. After the line "If a ${JIRA_PROJECT} key is already known, note it passively and do not ask again." (the last line before the closing `EOF`), add this line:

```
When you offer /jira-find here, include a brief description of what's been
discussed in this session so the search uses conversation content, not just
git state.
```

The final block should look like:

```bash
context=$(cat <<EOF
[Jira context — address the user's request first]
Branch: ${branch:-none} | ${jira_status}

Use your judgment: if meaningful work is clearly in progress (not a trivial
or very early exchange) AND no Jira issue is yet associated, offer to help
after addressing the user's primary request. When you do, use AskUserQuestion
with these options:
  - Find or create using current context
  - I have the key (they type ${JIRA_PROJECT}-XXXX)
  - Skip for now (write to \$TMPDIR/jira-skip-session)
  + Other / free-text (automatic — user types a description to search by)
If a ${JIRA_PROJECT} key is already known, note it passively and do not ask again.
When you offer /jira-find here, include a brief description of what's been
discussed in this session so the search uses conversation content, not just
git state.
EOF
)
```

- [ ] **Step 4: Update the injected-context text in `plugins/jira-workflow/hooks/scripts/context-monitor.sh`.** Find the `context=$(cat <<EOF` block. Replace the last two lines (currently "If no key is detected and meaningful work appears in progress, apply the same / judgment as the session-start prompt — offer to help only if it seems genuinely useful.") with:

```
If no key is detected and meaningful work appears in progress, /jira-find
can take a short summary of recent conversation to suggest matching issues
— pass that summary as the free-text argument.
```

The final block should look like:

```bash
context=$(cat <<EOF
[Jira context update — address the user's request first]
Branch: ${branch:-none} | ${JIRA_PROJECT} ${jira_status}

State changed since session start. If a ${JIRA_PROJECT} key is now detected and
wasn't before, note it passively after addressing the user's request.
If no key is detected and meaningful work appears in progress, /jira-find
can take a short summary of recent conversation to suggest matching issues
— pass that summary as the free-text argument.
EOF
)
```

- [ ] **Step 5: Run lint.**

Run:
```bash
bash ci/lint-skills.sh
```
Expected: passes.

- [ ] **Step 6: Run hook tests.**

Run:
```bash
bash ci/hook-tests/run.sh
```
Expected: passes. If any scenario fails because it asserted text that changed (e.g. searched for "apply the same judgment"), update that scenario's assertion to match the new text. None of the listed test assertions in this plan check for changed text, so no updates should be needed — but verify.

- [ ] **Step 7: Commit.**

```bash
git add \
  plugins/jira-workflow/skills/jira-find/SKILL.md \
  plugins/jira-workflow/references/conventions.md \
  plugins/jira-workflow/hooks/scripts/session-start.sh \
  plugins/jira-workflow/hooks/scripts/context-monitor.sh
git commit -m "feat(jira-workflow): teach main agent to supply conversation_summary

Three text surfaces updated so the main model knows when and how to pass
conversation summary to the analyzer / /jira-find:

- skills/jira-find: new 'Conversation Summary' step in Context Gathering
- references/conventions: new Signal Hierarchy paragraph
- session-start injected text: append /jira-find with conversation hint
- context-monitor injected text: replace 'apply same judgment' with
  /jira-find + summary hint"
```

---

## Task 10: Validate plugin and bump version

**Goal:** Run the full validation suite, fix anything that broke, and bump the plugin version since this is a feature change.

**Files:**
- Modify: `plugins/jira-workflow/.claude-plugin/plugin.json` (version bump)
- Modify: `.claude-plugin/marketplace.json` (sync the jira-workflow entry's version)

**Acceptance Criteria:**
- [ ] `bash ci/validate-plugins.sh` exits 0
- [ ] `bash ci/lint-skills.sh` exits 0
- [ ] `bash ci/hook-tests/run.sh` exits 0
- [ ] `bash ci/check-version-bumps.sh` exits 0 — version is bumped, manifest and marketplace agree
- [ ] `plugin.json` and `marketplace.json` both show version `0.1.4`

**Verify:** All four `bash ci/*.sh` commands above exit 0.

**Steps:**

- [ ] **Step 1: Run the full CI suite.**

Run:
```bash
bash ci/validate-plugins.sh && bash ci/lint-skills.sh && bash ci/hook-tests/run.sh && echo "ALL PASS"
```
Expected: `ALL PASS`. If anything fails, fix it before continuing.

- [ ] **Step 2: Bump `plugins/jira-workflow/.claude-plugin/plugin.json` version from `0.1.3` to `0.1.4`.**

Edit the file. Change:
```json
"version": "0.1.3",
```
to:
```json
"version": "0.1.4",
```

- [ ] **Step 3: Bump the matching entry in `.claude-plugin/marketplace.json`.**

Edit the file. Find the `jira-workflow` entry and change its `"version"` field from `0.1.3` to `0.1.4`.

Verify they agree:
```bash
jq -r '.version' plugins/jira-workflow/.claude-plugin/plugin.json
jq -r '.plugins[] | select(.name == "jira-workflow") | .version' .claude-plugin/marketplace.json
```
Both must print `0.1.4`.

- [ ] **Step 4: Run the version-bump check.**

Run:
```bash
bash ci/check-version-bumps.sh
```
Expected: exit 0. If the script reports the bump is insufficient (e.g. needs a minor bump instead of patch), bump to `0.2.0` instead and re-verify both files agree.

- [ ] **Step 5: Final full-suite run.**

Run:
```bash
bash ci/validate-plugins.sh && bash ci/lint-skills.sh && bash ci/hook-tests/run.sh && bash ci/check-version-bumps.sh && echo "GREEN"
```
Expected: `GREEN`.

- [ ] **Step 6: Commit.**

```bash
git add plugins/jira-workflow/.claude-plugin/plugin.json .claude-plugin/marketplace.json
git commit -m "chore(jira-workflow): bump version to 0.1.4

All-branches Jira context discovery and conversation_summary support.
See docs/specs/2026-05-12-jira-context-on-all-branches-design.md"
```

---

## Final Checklist

After all tasks complete:

- [ ] Spec requirements all implemented (re-skim `docs/specs/2026-05-12-jira-context-on-all-branches-design.md` and verify against acceptance criteria)
- [ ] All hook tests pass: `bash ci/hook-tests/run.sh`
- [ ] Plugin validation passes: `bash ci/validate-plugins.sh`
- [ ] Skill lint passes: `bash ci/lint-skills.sh`
- [ ] Version-bump check passes: `bash ci/check-version-bumps.sh`
- [ ] Followup issues remain open with the right framing:
  - [#11](https://github.com/logikone/claude-plugins/issues/11) — `jira-find` → analyzer delegation refactor
  - [#12](https://github.com/logikone/claude-plugins/issues/12) — analyzer tools watch-item

Once everything is green, the branch is ready for PR.
