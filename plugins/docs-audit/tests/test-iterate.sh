#!/usr/bin/env bash
set -uo pipefail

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

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
