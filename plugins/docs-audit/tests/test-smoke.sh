#!/usr/bin/env bash
# test-smoke.sh — end-to-end exercise of iterate.sh with mocked sub-agent output.
# Verifies: convergence emits DONE on two consecutive zero-add iterations,
# auto-fixes apply to human-facing files, denylist blocks SKILL.md modification.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ITERATE="$PLUGIN_ROOT/scripts/iterate.sh"

PASS=0
FAIL=0

# Setup a fake marketplace
tmp=$(mktemp -d); trap "rm -rf '$tmp'" EXIT
cd "$tmp"
git init -q
# Neutralize the user's global gitignore so test paths like plugins/foo are
# not silently excluded (e.g. a global `foo` rule would block `git add -A`).
git config core.excludesFile /dev/null
git config user.email "smoke@example.com"
git config user.name "Smoke"
mkdir -p .claude-plugin plugins/foo/skills/bar plugins/foo/.claude-plugin
echo '{"name":"smoke","plugins":[{"name":"foo","source":"./plugins/foo","version":"0.1.0"}]}' > .claude-plugin/marketplace.json
echo '{"name":"foo","version":"0.1.0","description":"x","author":{"name":"a","email":"b"}}' > plugins/foo/.claude-plugin/plugin.json
echo "# Plugin Foo" > plugins/foo/README.md
echo "---" > plugins/foo/skills/bar/SKILL.md
echo "name: bar" >> plugins/foo/skills/bar/SKILL.md
echo "description: ..." >> plugins/foo/skills/bar/SKILL.md
echo "---" >> plugins/foo/skills/bar/SKILL.md
git add -A && git commit -q -m "init"

# Iteration 1: one auto-fixable, one operational (must be filtered)
eval "$(bash "$ITERATE" start)"
cat > "$RUN_DIR/iteration-$ITERATION/findings.jsonl" <<'JSONL'
{"category":"coverage","severity":"low","files":["plugins/foo/README.md"],"description":"missing skill","recommendation":"add bullet","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/README.md","diff":"\n- bar — does things\n"}}
{"category":"drift","severity":"low","files":["plugins/foo/skills/bar/SKILL.md"],"description":"stale","recommendation":"update","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/skills/bar/SKILL.md","diff":"\n# extra content\n"}}
JSONL
APPLIED=$(bash "$ITERATE" apply-fixes "$RUN_DIR" "$ITERATION")
TOTAL=$(wc -l < "$RUN_DIR/iteration-$ITERATION/findings.jsonl")
echo "{\"findings_count\":$TOTAL,\"auto_fixed_count\":$APPLIED}" > "$RUN_DIR/iteration-$ITERATION/summary.json"
STATUS=$(bash "$ITERATE" check-convergence "$RUN_DIR" "$ITERATION" 10)

# Verify exactly one fix applied (the SKILL.md one was filtered)
if [[ "$APPLIED" == "1" ]]; then
  echo "  PASS: iter1 applied=1 (SKILL.md filtered)"; PASS=$((PASS+1))
else
  echo "  FAIL: iter1 applied=$APPLIED (expected 1)"; FAIL=$((FAIL+1))
fi
if grep -q "bar — does things" plugins/foo/README.md; then
  echo "  PASS: iter1 README.md was updated"; PASS=$((PASS+1))
else
  echo "  FAIL: iter1 README.md not updated"; FAIL=$((FAIL+1))
fi
if grep -q "# extra content" plugins/foo/skills/bar/SKILL.md; then
  echo "  FAIL: iter1 SKILL.md was modified — DENYLIST FAILED"; FAIL=$((FAIL+1))
else
  echo "  PASS: iter1 SKILL.md was NOT modified"; PASS=$((PASS+1))
fi
if [[ "$STATUS" == "CONTINUE" ]]; then
  echo "  PASS: iter1 status=CONTINUE"; PASS=$((PASS+1))
else
  echo "  FAIL: iter1 status=$STATUS"; FAIL=$((FAIL+1))
fi

# Iteration 2: zero findings, zero fixes
eval "$(bash "$ITERATE" start)"
: > "$RUN_DIR/iteration-$ITERATION/findings.jsonl"
APPLIED=$(bash "$ITERATE" apply-fixes "$RUN_DIR" "$ITERATION")
echo "{\"findings_count\":0,\"auto_fixed_count\":0}" > "$RUN_DIR/iteration-$ITERATION/summary.json"
STATUS=$(bash "$ITERATE" check-convergence "$RUN_DIR" "$ITERATION" 10)
if [[ "$STATUS" == "CONTINUE" ]]; then
  echo "  PASS: iter2 first zero → CONTINUE"; PASS=$((PASS+1))
else
  echo "  FAIL: iter2 status=$STATUS (expected CONTINUE, streak=1)"; FAIL=$((FAIL+1))
fi

# Iteration 3: zero again → DONE
eval "$(bash "$ITERATE" start)"
: > "$RUN_DIR/iteration-$ITERATION/findings.jsonl"
APPLIED=$(bash "$ITERATE" apply-fixes "$RUN_DIR" "$ITERATION")
echo "{\"findings_count\":0,\"auto_fixed_count\":0}" > "$RUN_DIR/iteration-$ITERATION/summary.json"
STATUS=$(bash "$ITERATE" check-convergence "$RUN_DIR" "$ITERATION" 10)
if [[ "$STATUS" == "DONE" ]]; then
  echo "  PASS: iter3 second zero → DONE"; PASS=$((PASS+1))
else
  echo "  FAIL: iter3 status=$STATUS (expected DONE, streak=2)"; FAIL=$((FAIL+1))
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
