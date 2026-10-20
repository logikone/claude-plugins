#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CI_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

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
  if echo "$output" | grep -q "$pattern"; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (pattern '$pattern' not in output)"; ((FAIL++)) || true
    echo "  Output: $output"
  fi
}

# Build a minimal valid plugin in tmpdir/NAME and write a matching marketplace.json
make_plugin() {
  local tmpdir="$1" name="$2"
  mkdir -p "$tmpdir/$name/.claude-plugin"
  cat > "$tmpdir/$name/.claude-plugin/plugin.json" <<JSON
{
  "name": "$name",
  "version": "1.0.0",
  "description": "Test plugin",
  "author": {"name": "Test", "email": "test@example.com"},
  "keywords": ["test"]
}
JSON
  cat > "$tmpdir/marketplace.json" <<JSON
{"plugins": [{"name": "$name", "source": "./$name", "version": "1.0.0"}]}
JSON
}

run_validate() {
  local plugins_dir="$1" marketplace="$2"
  PLUGINS_DIR="$plugins_dir" MARKETPLACE_JSON="$marketplace" \
    bash "$CI_DIR/validate-plugins.sh" 2>&1
}

# Test 1: valid plugin passes
T=$(mktemp -d)
make_plugin "$T" "valid-plugin"
out=$(run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 0 $rc "valid plugin exits 0"
rm -rf "$T"

# Test 2: missing plugin.json
T=$(mktemp -d); mkdir -p "$T/no-manifest"
out=$(run_validate "$T" /dev/null); rc=$?
assert_exit 1 $rc "missing plugin.json exits 1"
assert_output "not found" "$out" "missing plugin.json error message"
rm -rf "$T"

# Test 3: invalid JSON
T=$(mktemp -d); mkdir -p "$T/bad-json/.claude-plugin"
echo "{ not json" > "$T/bad-json/.claude-plugin/plugin.json"
out=$(run_validate "$T" /dev/null); rc=$?
assert_exit 1 $rc "invalid JSON exits 1"
assert_output "not valid JSON" "$out" "invalid JSON error message"
rm -rf "$T"

# Test 4: missing required field
T=$(mktemp -d); mkdir -p "$T/missing-field/.claude-plugin"
cat > "$T/missing-field/.claude-plugin/plugin.json" <<'JSON'
{"name":"missing-field","version":"1.0.0","author":{"name":"T","email":"t@t.com"}}
JSON
out=$(run_validate "$T" /dev/null); rc=$?
assert_exit 1 $rc "missing required field exits 1"
assert_output "missing required field" "$out" "missing field error message"
rm -rf "$T"

# Test 5: invalid semver
T=$(mktemp -d); mkdir -p "$T/bad-semver/.claude-plugin"
cat > "$T/bad-semver/.claude-plugin/plugin.json" <<'JSON'
{"name":"bad-semver","version":"1.0","description":"d","author":{"name":"T","email":"t@t.com"}}
JSON
out=$(run_validate "$T" /dev/null); rc=$?
assert_exit 1 $rc "invalid semver exits 1"
assert_output "not valid semver" "$out" "invalid semver error message"
rm -rf "$T"

# Test 6: name/directory mismatch
T=$(mktemp -d); mkdir -p "$T/dir-name/.claude-plugin"
cat > "$T/dir-name/.claude-plugin/plugin.json" <<'JSON'
{"name":"wrong-name","version":"1.0.0","description":"d","author":{"name":"T","email":"t@t.com"}}
JSON
out=$(run_validate "$T" /dev/null); rc=$?
assert_exit 1 $rc "name/dir mismatch exits 1"
assert_output "does not match directory" "$out" "name mismatch error message"
rm -rf "$T"

# Test 7: marketplace version mismatch
T=$(mktemp -d)
make_plugin "$T" "mismatch-plugin"
cat > "$T/marketplace.json" <<'JSON'
{"plugins":[{"name":"mismatch-plugin","source":"./mismatch-plugin","version":"9.9.9"}]}
JSON
out=$(run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 1 $rc "marketplace version mismatch exits 1"
assert_output "marketplace.json version" "$out" "marketplace mismatch error message"
rm -rf "$T"

# Test 8: hooks.json references missing script
T=$(mktemp -d)
make_plugin "$T" "hook-plugin"
mkdir -p "$T/hook-plugin/hooks"
cat > "$T/hook-plugin/hooks/hooks.json" <<'JSON'
{"hooks":{"PostToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash $CLAUDE_PLUGIN_ROOT/hooks/scripts/missing.sh"}]}]}}
JSON
out=$(run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 1 $rc "hooks referencing missing script exits 1"
assert_output "missing script" "$out" "missing script error message"
rm -rf "$T"

# Test 9: script missing shebang
T=$(mktemp -d)
make_plugin "$T" "shebang-plugin"
mkdir -p "$T/shebang-plugin/hooks/scripts"
echo "echo hello" > "$T/shebang-plugin/hooks/scripts/no-shebang.sh"
out=$(run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 1 $rc "script without shebang exits 1"
assert_output "missing shebang" "$out" "missing shebang error message"
rm -rf "$T"

# Test 10: two plugins both failing — neither should report "all checks passed"
T=$(mktemp -d)
mkdir -p "$T/plugin-a/.claude-plugin" "$T/plugin-b/.claude-plugin"
echo '{"name":"plugin-a","version":"1.0.0","author":{"name":"T","email":"t@t.com"}}' \
  > "$T/plugin-a/.claude-plugin/plugin.json"
echo '{"name":"plugin-b","version":"bad","description":"d","author":{"name":"T","email":"t@t.com"}}' \
  > "$T/plugin-b/.claude-plugin/plugin.json"
out=$(run_validate "$T" /dev/null); rc=$?
assert_exit 1 $rc "two failing plugins exits 1"
if echo "$out" | grep -q "all checks passed"; then
  echo "FAIL: two failing plugins (false pass reported)"; ((FAIL++)) || true
else
  echo "PASS: two failing plugins (no false pass)"; ((PASS++)) || true
fi
rm -rf "$T"

# Test 11: a failing helper test fails the run even when its file is not executable.
# The guard once tested -x, so a test committed with mode 100644 was skipped
# and its failures never reached CI.
T=$(mktemp -d)
make_plugin "$T" "valid-plugin"
mkdir -p "$T/valid-plugin/scripts/tests"
printf '#!/bin/bash\necho "FAIL: planted failure"\nexit 1\n' > "$T/valid-plugin/scripts/tests/planted-test.sh"
chmod 644 "$T/valid-plugin/scripts/tests/planted-test.sh"
out=$(run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 1 $rc "a failing helper test exits 1 even when its file is not executable"
assert_output "planted failure" "$out" "the non-executable helper test actually ran"
rm -rf "$T"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
