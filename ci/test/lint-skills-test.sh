#!/usr/bin/env bash
# Test driver for ci/lint-skills.sh — builds minimal plugin trees out of each
# fixture under ci/lint-skills.test/fixtures/, runs the linter against them,
# and asserts both exit code and diagnostic substring.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CI_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
FIXTURES_DIR="$CI_DIR/lint-skills.test/fixtures"
LINT="$CI_DIR/lint-skills.sh"

PASS=0
FAIL=0

assert_exit() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" -eq "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected exit $expected, got $actual)"; ((FAIL++)) || true
  fi
}

assert_output() {
  local pattern="$1" output="$2" desc="$3"
  if echo "$output" | grep -q -- "$pattern"; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (pattern '$pattern' not in output)"; ((FAIL++)) || true
    echo "----- output -----"
    echo "$output" | head -20
    echo "------------------"
  fi
}

# Build a minimal plugin tree at $tmpdir housing one SKILL.md sourced from a
# fixture file. The plugin manifest version stays in sync with marketplace.json
# so the version-sync check does not pollute unrelated fixture results.
build_plugin() {
  local tmpdir="$1" plugin_name="$2" skill_name="$3" skill_src="$4"
  mkdir -p "$tmpdir/plugins/$plugin_name/.claude-plugin"
  mkdir -p "$tmpdir/plugins/$plugin_name/skills/$skill_name"
  mkdir -p "$tmpdir/plugins/$plugin_name/references"
  mkdir -p "$tmpdir/.claude-plugin"

  cat > "$tmpdir/plugins/$plugin_name/.claude-plugin/plugin.json" <<JSON
{
  "name": "$plugin_name",
  "version": "1.0.0",
  "description": "fixture plugin",
  "author": {"name": "Test", "email": "test@example.com"},
  "keywords": ["test"]
}
JSON

  cat > "$tmpdir/.claude-plugin/marketplace.json" <<JSON
{"plugins":[{"name":"$plugin_name","source":"./plugins/$plugin_name","version":"1.0.0"}]}
JSON

  cp "$skill_src" "$tmpdir/plugins/$plugin_name/skills/$skill_name/SKILL.md"
}

run_lint() {
  local tmpdir="$1"
  PLUGINS_DIR="$tmpdir/plugins" \
  MARKETPLACE_JSON="$tmpdir/.claude-plugin/marketplace.json" \
  DEFERRED_TOOLS_FILE="$CI_DIR/deferred-tools.txt" \
    bash "$LINT" 2>&1
}

# ---------- fixture-driven tests ----------

# bad-frontmatter — fixture file uses dir name as skill name
T=$(mktemp -d)
build_plugin "$T" "p1" "bad-frontmatter" "$FIXTURES_DIR/bad-frontmatter.md"
out=$(run_lint "$T"); rc=$?
assert_exit 1 $rc "bad-frontmatter exits 1"
assert_output "missing required frontmatter key 'description'" "$out" "bad-frontmatter diagnostic"
rm -rf "$T"

# no-trigger-leadin
T=$(mktemp -d)
build_plugin "$T" "p1" "no-trigger-leadin" "$FIXTURES_DIR/no-trigger-leadin.md"
out=$(run_lint "$T"); rc=$?
assert_exit 1 $rc "no-trigger-leadin exits 1"
assert_output "description must start with" "$out" "no-trigger-leadin diagnostic"
rm -rf "$T"

# what-tail-description
T=$(mktemp -d)
build_plugin "$T" "p1" "what-tail-description" "$FIXTURES_DIR/what-tail-description.md"
out=$(run_lint "$T"); rc=$?
assert_exit 1 $rc "what-tail-description exits 1"
assert_output "workflow-summary sentence" "$out" "what-tail-description diagnostic"
rm -rf "$T"

# placeholder-leak
T=$(mktemp -d)
build_plugin "$T" "p1" "placeholder-leak" "$FIXTURES_DIR/placeholder-leak.md"
out=$(run_lint "$T"); rc=$?
assert_exit 1 $rc "placeholder-leak exits 1"
assert_output "placeholder leak in prose" "$out" "placeholder-leak diagnostic"
rm -rf "$T"

# broken-xref
T=$(mktemp -d)
build_plugin "$T" "p1" "broken-xref" "$FIXTURES_DIR/broken-xref.md"
out=$(run_lint "$T"); rc=$?
assert_exit 1 $rc "broken-xref exits 1"
assert_output "missing referenced doc" "$out" "broken-xref diagnostic"
rm -rf "$T"

# unannotated-deferred
T=$(mktemp -d)
build_plugin "$T" "p1" "unannotated-deferred" "$FIXTURES_DIR/unannotated-deferred.md"
out=$(run_lint "$T"); rc=$?
assert_exit 1 $rc "unannotated-deferred exits 1"
assert_output "no 'ToolSearch' annotation" "$out" "unannotated-deferred diagnostic"
rm -rf "$T"

# config-key-typo
T=$(mktemp -d)
build_plugin "$T" "p1" "config-key-typo" "$FIXTURES_DIR/config-key-typo.md"
out=$(run_lint "$T"); rc=$?
assert_exit 1 $rc "config-key-typo exits 1"
assert_output "config-key typo" "$out" "config-key-typo diagnostic"
rm -rf "$T"

# Issue brief reads
T=$(mktemp -d)
build_plugin "$T" "p1" "bad-brief" "$FIXTURES_DIR/bad-brief.md"
out=$(run_lint "$T"); rc=$?
assert_exit 1 $rc "bad-brief exits 1"
assert_output "SKILL.md:7:.*getJiraIssue" "$out" "raw issue read names the line"
assert_output "SKILL.md:8:.*Raw" "$out" "cat on the Raw path names the line"
assert_output "SKILL.md:9:.*Raw" "$out" "Read on the Raw path names the line"
rm -rf "$T"

for name in missing-raw-rule missing-retry-rule; do
  T=$(mktemp -d)
  build_plugin "$T" "jira-workflow" "$name" "$FIXTURES_DIR/$name.md"
  out=$(run_lint "$T"); rc=$?
  assert_exit 1 $rc "$name exits 1"
  case "$name" in
    missing-raw-rule) assert_output 'Pass the `Raw:` path to a script' "$out" "diagnostic names the raw path rule" ;;
    missing-retry-rule) assert_output 'do not retry through a raw `getJiraIssue`' "$out" "diagnostic names the retry rule" ;;
  esac
  rm -rf "$T"
done

T=$(mktemp -d)
build_plugin "$T" "jira-workflow" "direct-read" "$FIXTURES_DIR/direct-read.md"
out=$(run_lint "$T"); rc=$?
assert_exit 0 $rc "a skill outside the five can call getJiraIssue without issue_brief"
rm -rf "$T"

T=$(mktemp -d)
build_plugin "$T" "jira-workflow" "jira-start" "$FIXTURES_DIR/jira-start.md"
out=$(run_lint "$T"); rc=$?
assert_exit 0 $rc "the missing-tool and cold-cache branches pass"
skill="$T/plugins/jira-workflow/skills/jira-start/SKILL.md"
sed '/^allowed-tools:/d' "$FIXTURES_DIR/jira-start.md" > "$skill"
out=$(run_lint "$T"); rc=$?
assert_exit 1 $rc "jira-start must list issue_brief"
assert_output "SKILL.md:1:.*allowed-tools" "$out" "missing tool names the skill"
rm -rf "$T"

# The old fallback condition sent a deferred issue_brief to getJiraIssue.
T=$(mktemp -d)
build_plugin "$T" "jira-workflow" "jira-start" "$FIXTURES_DIR/jira-start.md"
skill="$T/plugins/jira-workflow/skills/jira-start/SKILL.md"
sed 's/is still missing after the ToolSearch load/is missing from the tool list/' "$FIXTURES_DIR/jira-start.md" > "$skill"
out=$(run_lint "$T"); rc=$?
assert_exit 1 $rc "the tool-list fallback condition fails"
assert_output "SKILL.md:10:.*getJiraIssue" "$out" "the tool-list fallback names the line"
rm -rf "$T"

# Skills that call Jira load the deferred tools and read the cached cloud ID.
for case in "ToolSearch:load the deferred tools with ToolSearch" "cloud-id get:read the cloud ID with jw-cache.sh cloud-id get"; do
  needle="${case%%:*}" message="${case#*:}"
  T=$(mktemp -d)
  build_plugin "$T" "jira-workflow" "jira-start" "$FIXTURES_DIR/jira-start.md"
  skill="$T/plugins/jira-workflow/skills/jira-start/SKILL.md"
  grep -vF -- "$needle" "$FIXTURES_DIR/jira-start.md" > "$skill"
  out=$(run_lint "$T"); rc=$?
  assert_exit 1 $rc "jira-start without $needle fails"
  assert_output "SKILL.md:1:.*$message" "$out" "the diagnostic names the $needle rule"
  rm -rf "$T"
done

T=$(mktemp -d)
build_plugin "$T" "jira-workflow" "jira-align" "$FIXTURES_DIR/jira-start.md"
skill="$T/plugins/jira-workflow/skills/jira-align/SKILL.md"
sed -e 's/^name: jira-start/name: jira-align/' -e '/ToolSearch\|cloud-id get/d' -e '/^allowed-tools:/d' "$FIXTURES_DIR/jira-start.md" > "$skill"
out=$(run_lint "$T"); rc=$?
assert_output_absent() { if echo "$2" | grep -q -- "$1"; then echo "FAIL: $3"; ((FAIL++)) || true; else echo "PASS: $3"; ((PASS++)) || true; fi; }
assert_output_absent "cloud-id get" "$out" "a skill outside the five needs no cloud-id rule"
rm -rf "$T"

for name in jira-start jira-done jira-create jira-pr jira-work; do
  skill="$CI_DIR/../plugins/jira-workflow/skills/$name/SKILL.md"
  grep -q 'ToolSearch' "$skill"; assert_exit 0 $? "$name loads the deferred tools with ToolSearch"
  grep -q 'cloud-id get' "$skill"; assert_exit 0 $? "$name reads the cached cloud ID"
done

for name in jira-start jira-quality jira-work jira-done jira-sprint; do
  skill="$CI_DIR/../plugins/jira-workflow/skills/$name/SKILL.md"
  yq -e --front-matter=extract '."allowed-tools"[] | select(. == "mcp__jira-workflow__issue_brief")' "$skill" >/dev/null 2>&1
  assert_exit 0 $? "$name lists issue_brief in allowed-tools"
done

# version-drift — versions in plugin.json and marketplace.json don't match
T=$(mktemp -d)
mkdir -p "$T/plugins/p1/.claude-plugin" "$T/plugins/p1/skills/ok-skill" "$T/.claude-plugin"
cat > "$T/plugins/p1/.claude-plugin/plugin.json" <<'JSON'
{"name":"p1","version":"1.0.0","description":"d","author":{"name":"T","email":"t@t.com"}}
JSON
cat > "$T/.claude-plugin/marketplace.json" <<'JSON'
{"plugins":[{"name":"p1","source":"./plugins/p1","version":"9.9.9"}]}
JSON
cat > "$T/plugins/p1/skills/ok-skill/SKILL.md" <<'MD'
---
name: ok-skill
description: Use when verifying version-drift detection.
---
# OK
MD
out=$(run_lint "$T"); rc=$?
assert_exit 1 $rc "version-drift exits 1"
assert_output "version drift" "$out" "version-drift diagnostic"
rm -rf "$T"

# clean-skill — should pass
T=$(mktemp -d)
mkdir -p "$T/plugins/p1/.claude-plugin" "$T/plugins/p1/skills/clean-skill" "$T/plugins/p1/references" "$T/.claude-plugin"
cat > "$T/plugins/p1/.claude-plugin/plugin.json" <<'JSON'
{"name":"p1","version":"1.0.0","description":"d","author":{"name":"T","email":"t@t.com"}}
JSON
cat > "$T/.claude-plugin/marketplace.json" <<'JSON'
{"plugins":[{"name":"p1","source":"./plugins/p1","version":"1.0.0"}]}
JSON
cat > "$T/plugins/p1/skills/clean-skill/SKILL.md" <<'MD'
---
name: clean-skill
description: >
  Use when the user wants to verify that a clean skill passes the linter.
  Triggers on "test the linter" or "make sure clean skills pass".
---

# Clean Skill

A minimal skill that passes every check.
MD
out=$(run_lint "$T"); rc=$?
assert_exit 0 $rc "clean-skill exits 0"
assert_output "all checks passed" "$out" "clean-skill success message"
rm -rf "$T"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
