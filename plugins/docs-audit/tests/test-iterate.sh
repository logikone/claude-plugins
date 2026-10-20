#!/usr/bin/env bash
set -uo pipefail

# Neutralize the user's global/system git config so tests are hermetic.
# Without this, a user-level ~/.gitignore that ignores e.g. `foo/` would silently
# swallow `git add -- <path>` calls inside iterate.sh and make assertions flaky.
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ITERATE="$PLUGIN_ROOT/scripts/iterate.sh"

PASS=0
FAIL=0

assert_eq() {
  local label="$1"; local expected="$2"; local actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  PASS: $label"
    PASS=$((PASS+1))
  else
    echo "  FAIL: $label (expected '$expected', got '$actual')"
    FAIL=$((FAIL+1))
  fi
}

setup_repo() {
  local tmp; tmp=$(mktemp -d)
  ( cd "$tmp"
    git init -q
    git config user.email "test@example.com"
    git config user.name "Test"
    echo "# Root README" > README.md
    mkdir -p plugins/foo/skills/bar
    printf -- '---\nname: bar\ndescription: ...\n---\n' > plugins/foo/skills/bar/SKILL.md
    echo "# Plugin Foo" > plugins/foo/README.md
    git add -A && git commit -q -m "init"
  )
  echo "$tmp"
}


# Scenario 1: start creates run dir
test_start_first() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  local out; out=$(bash "$ITERATE" start)
  local run_dir; run_dir=$(echo "$out" | grep '^RUN_DIR=' | cut -d= -f2)
  local iter; iter=$(echo "$out" | grep '^ITERATION=' | cut -d= -f2)
  assert_eq "start_first: ITERATION=1" "1" "$iter"
  if [[ -d "$run_dir/iteration-1" ]]; then
    echo "  PASS: start_first: iteration-1 dir created"; PASS=$((PASS+1))
  else
    echo "  FAIL: start_first: iteration-1 dir missing"; FAIL=$((FAIL+1))
  fi
  if [[ -f "$run_dir/run-meta.json" ]]; then
    echo "  PASS: start_first: run-meta.json created"; PASS=$((PASS+1))
  else
    echo "  FAIL: start_first: run-meta.json missing"; FAIL=$((FAIL+1))
  fi
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: iterate.sh start (first call)"
test_start_first

# Scenario 2: start reuses run dir, increments iteration
test_start_subsequent() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  # Mark iteration-1 done
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  echo '{"findings_count":0,"auto_fixed_count":0}' > "$run_dir/iteration-1/summary.json"
  local out; out=$(bash "$ITERATE" start)
  local iter; iter=$(echo "$out" | grep '^ITERATION=' | cut -d= -f2)
  assert_eq "start_subsequent: ITERATION=2" "2" "$iter"
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: iterate.sh start (subsequent call)"
test_start_subsequent

# Scenario 2b: start reuses the run dir on a host whose stat is GNU stat.
# GNU stat reads -f as "filesystem status". `stat -f %m FILE` then prints a
# multi-line report on stdout and exits non-zero, so a script that tries the BSD
# form first reads that report as the mtime. A stub stands in for GNU stat, so
# macOS can reproduce what the Linux CI runner does.
test_start_gnu_stat() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  local stub; stub=$(mktemp -d)
  cat > "$stub/stat" <<'STUB'
#!/bin/bash
if [ "${1:-}" = "-f" ]; then
  echo "  File: \"${3:-}\""
  echo "    ID: 0 Namelen: 255 Type: ext2/ext3"
  exit 1
fi
if [ "${1:-}" = "-c" ]; then date +%s; exit 0; fi
exit 1
STUB
  chmod +x "$stub/stat"
  cd "$repo"
  PATH="$stub:$PATH" bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  echo '{"findings_count":0,"auto_fixed_count":0}' > "$run_dir/iteration-1/summary.json"
  local out; out=$(PATH="$stub:$PATH" bash "$ITERATE" start 2>&1)
  local iter; iter=$(echo "$out" | grep '^ITERATION=' | cut -d= -f2)
  assert_eq "start_gnu_stat: ITERATION=2 with GNU stat" "2" "$iter"
  cd "$saved_pwd"
  rm -rf "$repo" "$stub"
}
echo "TEST: iterate.sh start (GNU stat host)"
test_start_gnu_stat

# Scenario 3: apply-fixes gates operational paths
test_apply_fixes_gate() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  local iter_dir="$run_dir/iteration-1"
  # Two findings — one human-facing (auto-fixable), one operational (must be filtered)
  cat > "$iter_dir/findings.jsonl" <<'JSONL'
{"category":"coverage","severity":"low","files":["plugins/foo/README.md"],"description":"missing skill","recommendation":"add bullet","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/README.md","diff":"\n- bar — does things\n"}}
{"category":"drift","severity":"low","files":["plugins/foo/skills/bar/SKILL.md"],"description":"stale desc","recommendation":"update","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/skills/bar/SKILL.md","diff":"\n# extra\n"}}
JSONL
  local applied; applied=$(bash "$ITERATE" apply-fixes "$run_dir" 1)
  assert_eq "apply_fixes_gate: applied=1" "1" "$applied"
  if grep -q "bar — does things" plugins/foo/README.md; then
    echo "  PASS: apply_fixes_gate: human-facing fix applied"; PASS=$((PASS+1))
  else
    echo "  FAIL: apply_fixes_gate: human-facing fix not applied"; FAIL=$((FAIL+1))
  fi
  if grep -q "# extra" plugins/foo/skills/bar/SKILL.md; then
    echo "  FAIL: apply_fixes_gate: SKILL.md was modified — denylist failed"; FAIL=$((FAIL+1))
  else
    echo "  PASS: apply_fixes_gate: SKILL.md was NOT modified"; PASS=$((PASS+1))
  fi
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: apply-fixes respects denylist"
test_apply_fixes_gate

# Scenario 4: check-convergence outputs CONTINUE/DONE/TIMEOUT
test_check_convergence() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  # iteration 1: 5 findings, 3 fixes → CONTINUE, streak resets
  echo '{"findings_count":5,"auto_fixed_count":3}' > "$run_dir/iteration-1/summary.json"
  local out; out=$(bash "$ITERATE" check-convergence "$run_dir" 1 10)
  assert_eq "convergence: nonzero → CONTINUE" "CONTINUE" "$out"
  # Set up iteration 2 with zero adds
  mkdir -p "$run_dir/iteration-2"
  echo '{"findings_count":0,"auto_fixed_count":0}' > "$run_dir/iteration-2/summary.json"
  out=$(bash "$ITERATE" check-convergence "$run_dir" 2 10)
  assert_eq "convergence: first zero → CONTINUE (streak=1)" "CONTINUE" "$out"
  mkdir -p "$run_dir/iteration-3"
  echo '{"findings_count":0,"auto_fixed_count":0}' > "$run_dir/iteration-3/summary.json"
  out=$(bash "$ITERATE" check-convergence "$run_dir" 3 10)
  assert_eq "convergence: second zero → DONE (streak=2)" "DONE" "$out"
  # Timeout case
  mkdir -p "$run_dir/iteration-10"
  echo '{"findings_count":1,"auto_fixed_count":0}' > "$run_dir/iteration-10/summary.json"
  out=$(bash "$ITERATE" check-convergence "$run_dir" 10 10)
  assert_eq "convergence: at max → TIMEOUT" "TIMEOUT" "$out"
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: check-convergence state machine"
test_check_convergence

# Scenario 5: apply-fixes leaves dirty working-tree state untouched.
# Regression test for the `git add -A` hijack bug — only audit-applied paths
# should be staged into the per-category commit, never developer WIP or the
# plugin's own .docs-audit/state/ runtime files.
test_dirty_working_tree() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  # Developer has WIP unrelated to the audit.
  echo "WIP edit by developer" >> README.md
  echo "# brand new file" > UNRELATED_WIP.md
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  local iter_dir="$run_dir/iteration-1"
  cat > "$iter_dir/findings.jsonl" <<'JSONL'
{"category":"coverage","severity":"low","files":["plugins/foo/README.md"],"description":"missing skill","recommendation":"add bullet","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/README.md","diff":"\n- bar — does things\n"}}
JSONL
  local applied; applied=$(bash "$ITERATE" apply-fixes "$run_dir" 1)
  assert_eq "dirty_working_tree: applied=1" "1" "$applied"
  # The audit's commit must include only plugins/foo/README.md.
  local committed_files; committed_files=$(git log -1 --name-only --pretty=format: | sed '/^$/d' | sort)
  assert_eq "dirty_working_tree: only audit path committed" "plugins/foo/README.md" "$committed_files"
  # Developer's WIP edit must still be unstaged.
  if git diff --quiet -- README.md; then
    echo "  FAIL: dirty_working_tree: README.md WIP edit was swept into commit"; FAIL=$((FAIL+1))
  else
    echo "  PASS: dirty_working_tree: README.md WIP edit still unstaged"; PASS=$((PASS+1))
  fi
  # Untracked WIP file must still be untracked (not committed).
  if git ls-files --error-unmatch UNRELATED_WIP.md >/dev/null 2>&1; then
    echo "  FAIL: dirty_working_tree: UNRELATED_WIP.md was committed"; FAIL=$((FAIL+1))
  else
    echo "  PASS: dirty_working_tree: UNRELATED_WIP.md still untracked"; PASS=$((PASS+1))
  fi
  # .docs-audit/state/ runtime files must not be committed.
  if git ls-files --error-unmatch .docs-audit/state/ >/dev/null 2>&1; then
    echo "  FAIL: dirty_working_tree: .docs-audit/state/ was committed"; FAIL=$((FAIL+1))
  else
    echo "  PASS: dirty_working_tree: .docs-audit/state/ not committed"; PASS=$((PASS+1))
  fi
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: apply-fixes does not hijack dirty working tree"
test_dirty_working_tree

# Scenario 6: apply-fixes tolerates malformed findings.jsonl lines.
# Regression test for `set -euo pipefail` + jq exit 5 on non-JSON input.
test_malformed_findings() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  local iter_dir="$run_dir/iteration-1"
  # One valid line, one garbage line, one valid line again.
  cat > "$iter_dir/findings.jsonl" <<'JSONL'
{"category":"coverage","severity":"low","files":["plugins/foo/README.md"],"description":"missing","recommendation":"add","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/README.md","diff":"\n- valid line 1\n"}}
this is not json at all — should be skipped
{"category":"coverage","severity":"low","files":["README.md"],"description":"missing","recommendation":"add","fix_class":"auto","auto_fix":{"operation":"append","path":"README.md","diff":"\n- valid line 2\n"}}
JSONL
  local applied; applied=$(bash "$ITERATE" apply-fixes "$run_dir" 1)
  assert_eq "malformed_findings: applied=2 (garbage line skipped)" "2" "$applied"
  if grep -q "valid line 1" plugins/foo/README.md; then
    echo "  PASS: malformed_findings: first valid finding applied"; PASS=$((PASS+1))
  else
    echo "  FAIL: malformed_findings: first valid finding not applied"; FAIL=$((FAIL+1))
  fi
  if grep -q "valid line 2" README.md; then
    echo "  PASS: malformed_findings: second valid finding applied"; PASS=$((PASS+1))
  else
    echo "  FAIL: malformed_findings: second valid finding not applied"; FAIL=$((FAIL+1))
  fi
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: apply-fixes tolerates malformed findings.jsonl lines"
test_malformed_findings

# Scenario 7: check-convergence tolerates a run-meta.json missing converged_streak.
# Regression test for `set -u` + literal "null" arithmetic.
test_missing_streak_field() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  # Strip converged_streak from run-meta.json.
  local meta="$run_dir/run-meta.json"
  jq 'del(.converged_streak)' "$meta" > "$meta.tmp" && mv "$meta.tmp" "$meta"
  echo '{"findings_count":0,"auto_fixed_count":0}' > "$run_dir/iteration-1/summary.json"
  local out; out=$(bash "$ITERATE" check-convergence "$run_dir" 1 10)
  assert_eq "missing_streak_field: first zero → CONTINUE (streak=1 from default 0)" "CONTINUE" "$out"
  # And run-meta.json should now have streak=1 written back.
  local streak_after; streak_after=$(jq -r '.converged_streak' "$meta")
  assert_eq "missing_streak_field: streak written back as 1" "1" "$streak_after"
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: check-convergence handles missing converged_streak"
test_missing_streak_field

# Scenario 8: a failed `patch` leaves no .orig or .rej artifacts.
test_failed_patch_no_artifacts() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  local iter_dir="$run_dir/iteration-1"
  # An `edit` finding whose unified diff will not apply (wrong context lines).
  cat > "$iter_dir/findings.jsonl" <<'JSONL'
{"category":"drift","severity":"low","files":["README.md"],"description":"stale","recommendation":"refresh","fix_class":"auto","auto_fix":{"operation":"edit","path":"README.md","diff":"--- README.md\n+++ README.md\n@@ -1,1 +1,1 @@\n-CONTEXT THAT DOES NOT EXIST\n+REPLACEMENT\n"}}
JSONL
  local applied; applied=$(bash "$ITERATE" apply-fixes "$run_dir" 1)
  assert_eq "failed_patch_no_artifacts: applied=0" "0" "$applied"
  # No .orig or .rej files anywhere under the repo.
  local orig_count; orig_count=$(find . -name '*.orig' -not -path './.git/*' 2>/dev/null | wc -l | tr -d ' ')
  assert_eq "failed_patch_no_artifacts: zero .orig files" "0" "$orig_count"
  local rej_count; rej_count=$(find . -name '*.rej' -not -path './.git/*' 2>/dev/null | wc -l | tr -d ' ')
  assert_eq "failed_patch_no_artifacts: zero .rej files" "0" "$rej_count"
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: failed patch leaves no .orig or .rej artifacts"
test_failed_patch_no_artifacts

# Scenario 9: merge-findings must not fuse two findings when a sub-agent's file
# lacks a trailing newline — plain `cat` silently destroys both.
test_merge_findings() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  local iter_dir="$run_dir/iteration-1"
  # drift.jsonl deliberately ends without a newline.
  printf '%s' '{"category":"drift","severity":"low","files":["README.md"],"description":"a","recommendation":"a","fix_class":"flag-only"}' > "$iter_dir/drift.jsonl"
  printf '%s\n' '{"category":"coverage","severity":"low","files":["README.md"],"description":"b","recommendation":"b","fix_class":"flag-only"}' > "$iter_dir/coverage.jsonl"
  local total; total=$(bash "$ITERATE" merge-findings "$run_dir" 1)
  assert_eq "merge_findings: both findings survive a missing trailing newline" "2" "$total"
  local parsed; parsed=$(jq -s 'length' "$iter_dir/findings.jsonl" 2>/dev/null || echo "PARSE-ERROR")
  assert_eq "merge_findings: merged file is valid JSONL" "2" "$parsed"
  # Re-merging must be idempotent — findings.jsonl must not fold into itself.
  total=$(bash "$ITERATE" merge-findings "$run_dir" 1)
  assert_eq "merge_findings: re-merge does not double-count" "2" "$total"
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: merge-findings survives a missing trailing newline"
test_merge_findings

# Scenario 10: counts are of well-formed findings, not lines. A blank line or a
# stray line of sub-agent prose must not inflate the count and stall convergence.
test_count_findings() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  local iter_dir="$run_dir/iteration-1"
  cat > "$iter_dir/findings.jsonl" <<'JSONL'
{"category":"drift","severity":"low","files":["README.md"],"description":"a","recommendation":"a","fix_class":"flag-only"}

Here is some prose the sub-agent should not have emitted.
JSONL
  local total; total=$(bash "$ITERATE" count-findings "$run_dir" 1)
  assert_eq "count_findings: blank lines and prose are not findings" "1" "$total"
  # An absent findings file is zero, not an error.
  rm -f "$iter_dir/findings.jsonl"
  total=$(bash "$ITERATE" count-findings "$run_dir" 1)
  assert_eq "count_findings: missing findings file counts as 0" "0" "$total"
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: count-findings counts objects, not lines"
test_count_findings

# Scenario 11: summarize writes the summary the convergence check reads.
test_summarize() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  local iter_dir="$run_dir/iteration-1"
  printf '%s\n' '{"category":"drift","severity":"low","files":["README.md"],"description":"a","recommendation":"a","fix_class":"flag-only"}' > "$iter_dir/findings.jsonl"
  bash "$ITERATE" summarize "$run_dir" 1 3 >/dev/null
  assert_eq "summarize: findings_count from the findings file" "1" "$(jq -r .findings_count "$iter_dir/summary.json")"
  assert_eq "summarize: auto_fixed_count from the argument" "3" "$(jq -r .auto_fixed_count "$iter_dir/summary.json")"
  # check-convergence must be able to consume what summarize wrote.
  local status; status=$(bash "$ITERATE" check-convergence "$run_dir" 1 10)
  assert_eq "summarize: output feeds check-convergence" "CONTINUE" "$status"
  # A non-numeric applied count is a caller error, not a silently bad summary.
  if bash "$ITERATE" summarize "$run_dir" 1 "not-a-number" >/dev/null 2>&1; then
    echo "  FAIL: summarize: accepted a non-numeric applied count"; FAIL=$((FAIL+1))
  else
    echo "  PASS: summarize: rejected a non-numeric applied count"; PASS=$((PASS+1))
  fi
  # Zero findings with zero fixes is the convergence signal.
  : > "$iter_dir/findings.jsonl"
  bash "$ITERATE" summarize "$run_dir" 1 0 >/dev/null
  assert_eq "summarize: empty findings file is 0" "0" "$(jq -r .findings_count "$iter_dir/summary.json")"
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: summarize writes summary.json from the findings file"
test_summarize

# Scenario 12: every subcommand works from a subdirectory. The ralph-loop re-feed
# has no guarantee about the cwd it lands in.
test_runs_from_subdirectory() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  mkdir -p nested/deeper
  local out; out=$(cd nested/deeper && bash "$ITERATE" start)
  local run_dir; run_dir=$(echo "$out" | grep '^RUN_DIR=' | cut -d= -f2)
  # RUN_DIR must resolve from the *caller's* cwd, not only from the repo root —
  # the model evaluates it in a shell that never moved.
  if (cd nested/deeper && [[ -d "$run_dir/iteration-1" ]]); then
    echo "  PASS: runs_from_subdirectory: RUN_DIR resolves from the caller's cwd"; PASS=$((PASS+1))
  else
    echo "  FAIL: runs_from_subdirectory: RUN_DIR is not caller-resolvable (RUN_DIR=$run_dir)"; FAIL=$((FAIL+1))
  fi
  printf '%s\n' '{"category":"coverage","severity":"low","files":["plugins/foo/README.md"],"description":"missing","recommendation":"add","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/README.md","diff":"\n- bar\n"}}' > "$run_dir/iteration-1/findings.jsonl"
  local applied; applied=$(cd nested/deeper && bash "$ITERATE" apply-fixes "$run_dir" 1)
  assert_eq "runs_from_subdirectory: apply-fixes applied=1" "1" "$applied"
  if grep -q -- "- bar" plugins/foo/README.md; then
    echo "  PASS: runs_from_subdirectory: fix landed on the root-relative path"; PASS=$((PASS+1))
  else
    echo "  FAIL: runs_from_subdirectory: fix did not land"; FAIL=$((FAIL+1))
  fi
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: subcommands work from a subdirectory"
test_runs_from_subdirectory

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
