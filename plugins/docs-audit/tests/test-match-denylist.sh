#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
MATCH="$PLUGIN_ROOT/scripts/match-denylist.sh"

PASS=0
FAIL=0

expect_match() {
  local path="$1"; local label="${2:-$path}"
  if bash "$MATCH" "$path" >/dev/null 2>&1; then
    echo "  PASS: $label (matched)"
    PASS=$((PASS+1))
  else
    echo "  FAIL: $label (expected match, did not)"
    FAIL=$((FAIL+1))
  fi
}

expect_no_match() {
  local path="$1"; local label="${2:-$path}"
  if ! bash "$MATCH" "$path" >/dev/null 2>&1; then
    echo "  PASS: $label (no match)"
    PASS=$((PASS+1))
  else
    echo "  FAIL: $label (expected no match, but matched)"
    FAIL=$((FAIL+1))
  fi
}

echo "TEST: base patterns match"
expect_match "plugins/jira-workflow/skills/jira-find/SKILL.md" "skills/SKILL.md"
expect_match "plugins/jira-workflow/agents/jira-context-analyzer.md" "agents/*.md"
expect_match "plugins/jira-workflow/hooks/hooks.json" "hooks/hooks.json"
expect_match "plugins/jira-workflow/hooks/scripts/foo.sh" "hooks/scripts/*"
expect_match "plugins/jira-workflow/references/conventions.md" "references/*.md"
expect_match "plugins/jira-workflow/.claude-plugin/plugin.json" "plugin.json"
expect_match ".claude-plugin/marketplace.json" "marketplace.json"
expect_match "CLAUDE.md" "root CLAUDE.md"
expect_match "plugins/foo/CLAUDE.md" "nested CLAUDE.md"
expect_match "AGENTS.md" "root AGENTS.md"
expect_match "plugins/foo/AGENTS.md" "nested AGENTS.md"

echo "TEST: human-facing paths do not match"
expect_no_match "README.md" "root README"
expect_no_match "plugins/jira-workflow/README.md" "plugin README"
expect_no_match "plugins/jira-workflow/settings.example.md" "settings example"
expect_no_match "plans/01-foo.md" "plans/"
expect_no_match "docs/specs/foo.md" "docs/"

echo "TEST: extra_operational_paths via config"
tmp=$(mktemp -d); trap "rm -rf '$tmp'" EXIT
saved_pwd="$PWD"
cd "$tmp"
cat > .docs-audit.json <<'JSON'
{"extra_operational_paths":["secret/**","internal/*.md"]}
JSON
if bash "$MATCH" "secret/foo.md" >/dev/null 2>&1; then
  echo "  PASS: extra path secret/foo.md matched"
  PASS=$((PASS+1))
else
  echo "  FAIL: extra path secret/foo.md did not match"
  FAIL=$((FAIL+1))
fi
if bash "$MATCH" "internal/note.md" >/dev/null 2>&1; then
  echo "  PASS: extra path internal/note.md matched"
  PASS=$((PASS+1))
else
  echo "  FAIL: extra path internal/note.md did not match"
  FAIL=$((FAIL+1))
fi
if bash "$MATCH" "public/note.md" >/dev/null 2>&1; then
  echo "  FAIL: public/note.md should not match"
  FAIL=$((FAIL+1))
else
  echo "  PASS: public/note.md correctly did not match"
  PASS=$((PASS+1))
fi
cd "$saved_pwd"

echo "TEST: malformed extra_operational_paths — warns and falls back"
tmp=$(mktemp -d); trap "rm -rf '$tmp'" EXIT
saved_pwd="$PWD"
cd "$tmp"

# Case A: not-an-array value
echo '{"extra_operational_paths":"oops-string-not-array"}' > .docs-audit.json
err=$(bash "$MATCH" "secrets/foo.md" 2>&1 >/dev/null) && rc=0 || rc=$?
if [[ "$rc" == "1" && "$err" == *"WARN"* ]]; then
  echo "  PASS: malformed array type warns and exits 1 for non-base path"
  PASS=$((PASS+1))
else
  echo "  FAIL: expected exit 1 + WARN; got rc=$rc err='$err'"
  FAIL=$((FAIL+1))
fi

# Case B: malformed JSON
echo '{not valid json' > .docs-audit.json
err=$(bash "$MATCH" "secrets/foo.md" 2>&1 >/dev/null) && rc=0 || rc=$?
if [[ "$rc" == "1" && "$err" == *"WARN"* ]]; then
  echo "  PASS: malformed JSON warns and exits 1 for non-base path"
  PASS=$((PASS+1))
else
  echo "  FAIL: expected exit 1 + WARN; got rc=$rc err='$err'"
  FAIL=$((FAIL+1))
fi

cd "$saved_pwd"

echo "TEST: extras resolve from the repo root, not the cwd"
tmp=$(mktemp -d); trap "rm -rf '$tmp'" EXIT
saved_pwd="$PWD"
cd "$tmp"
git init -q .
cat > .docs-audit.json <<'JSON'
{"extra_operational_paths":["secret/**"]}
JSON
mkdir -p nested/deeper
if (cd nested/deeper && bash "$MATCH" "secret/foo.md" >/dev/null 2>&1); then
  echo "  PASS: extras still apply when invoked from a subdirectory"
  PASS=$((PASS+1))
else
  echo "  FAIL: extras were lost when invoked from a subdirectory"
  FAIL=$((FAIL+1))
fi
cd "$saved_pwd"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
