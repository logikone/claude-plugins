#!/usr/bin/env bash
# test-audit-prompt.sh — contract tests for the audit-prompt.md template.
#
# audit-prompt.md is handed to ralph-loop and re-fed by its Stop hook, outside the
# skill's context. Any plugin-relative path or unsubstituted placeholder that
# reaches that hand-off breaks every iteration after the first, silently, in the
# consuming repo — nowhere these tests could see it. So the template contract is
# tested statically instead.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROMPT="$PLUGIN_ROOT/references/audit-prompt.md"
SKILL="$PLUGIN_ROOT/skills/docs-audit/SKILL.md"
ITERATE="$PLUGIN_ROOT/scripts/iterate.sh"

PASS=0
FAIL=0

ok()   { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad()  { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

echo "TEST: no plugin-relative script paths survive in dispatched content"
for f in "$PROMPT" "$SKILL"; do
  # `plugins/docs-audit/...` only resolves when the cwd happens to be this
  # marketplace repo. In a consuming repo the plugin lives in the plugin cache.
  if grep -n 'plugins/docs-audit/scripts' "$f" >/dev/null 2>&1; then
    bad "$(basename "$f") references plugins/docs-audit/scripts"
  else
    ok "$(basename "$f") has no plugin-relative script path"
  fi
done

echo "TEST: every placeholder in the template is substituted by SKILL.md"
PLACEHOLDERS=$(grep -o '__DOCS_AUDIT_[A-Z_]*__' "$PROMPT" | sort -u)
if [[ -z "$PLACEHOLDERS" ]]; then
  bad "audit-prompt.md has no placeholders — it should be a template"
else
  ok "audit-prompt.md is a template ($(echo "$PLACEHOLDERS" | wc -l | tr -d ' ') placeholders)"
fi
while IFS= read -r ph; do
  [[ -z "$ph" ]] && continue
  if grep -q "s|$ph|" "$SKILL"; then
    ok "SKILL.md substitutes $ph"
  else
    bad "SKILL.md never substitutes $ph"
  fi
done <<<"$PLACEHOLDERS"

echo "TEST: substitution leaves nothing behind and yields real paths"
SUBBED=$(sed \
  -e "s|__DOCS_AUDIT_SCRIPTS__|$PLUGIN_ROOT/scripts|g" \
  -e "s|__DOCS_AUDIT_REFS__|$PLUGIN_ROOT/references|g" \
  "$PROMPT")
if grep -q '__DOCS_AUDIT_' <<<"$SUBBED"; then
  bad "a placeholder survived substitution"
else
  ok "no placeholder survives substitution"
fi

# Every absolute path the substituted prompt tells an agent to run must exist.
while IFS= read -r referenced; do
  [[ -z "$referenced" ]] && continue
  if [[ -e "$referenced" ]]; then
    ok "referenced file exists: ${referenced#"$PLUGIN_ROOT"/}"
  else
    bad "referenced file missing: $referenced"
  fi
done < <(grep -o "$PLUGIN_ROOT/\(scripts\|references\)/[A-Za-z0-9._-]*" <<<"$SUBBED" \
           | sed 's/[.]$//' | sort -u)

echo "TEST: iterate.sh subcommands named in the prompt exist"
while IFS= read -r sub; do
  [[ -z "$sub" ]] && continue
  if grep -qE "^  $sub\)" "$ITERATE"; then
    ok "iterate.sh implements '$sub'"
  else
    bad "prompt calls 'iterate.sh $sub' but the script has no such subcommand"
  fi
done < <(grep -o 'iterate\.sh [a-z-]*' "$PROMPT" | awk '{print $2}' | sort -u)

echo "TEST: the shared sub-agent contract is stated once"
CONTRACT_COUNT=$(grep -c 'You are a detection sub-agent of the docs-audit loop' "$PROMPT")
if [[ "$CONTRACT_COUNT" == "1" ]]; then
  ok "the sub-agent contract appears exactly once"
else
  bad "the sub-agent contract appears $CONTRACT_COUNT times — it must be shared, not copied"
fi

# The denylist gate is the guarantee that operational files are never written.
# It belongs in the shared contract, not in per-agent prose where one agent can
# quietly omit it (plan-hygiene-agent did).
# Count only within the five per-agent mission blocks, which run from the first
# "### <name>-agent" heading to the merge step that closes Phase 1. Mentions in
# the shared contract and in the Phase 2 narrative are correct and expected.
MISSIONS=$(awk '/^### drift-agent/{f=1} /^After all five sub-agents complete/{f=0} f' "$PROMPT")
GATE_COUNT=$(grep -c 'match-denylist\.sh' <<<"$MISSIONS" || true)
if [[ "$GATE_COUNT" == "0" ]]; then
  ok "no per-agent mission restates the denylist gate"
else
  bad "$GATE_COUNT per-agent mission(s) restate the denylist gate — copies drift"
fi

# Same reasoning for the read-only guarantee: one statement, in the contract.
RO_COUNT=$(grep -ci 'output only jsonl\|do not modify' <<<"$MISSIONS" || true)
if [[ "$RO_COUNT" == "0" ]]; then
  ok "no per-agent mission restates the read-only rule"
else
  bad "$RO_COUNT per-agent mission(s) restate the read-only rule"
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
