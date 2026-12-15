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

# assert_no_output PATTERN OUTPUT DESC: pass when the pattern is absent.
assert_no_output() {
  local pattern="$1" output="$2" desc="$3"
  if echo "$output" | grep -q "$pattern"; then
    echo "FAIL: $desc (pattern '$pattern' found in output)"; ((FAIL++)) || true
  else
    echo "PASS: $desc"; ((PASS++)) || true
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

# run_validate PLUGINS_DIR MARKETPLACE: run the validator on a fixture. The hook suite
# and the helper tests ignore the fixture and test the real plugins, so every run
# would repeat the same 40 seconds of work. The cases here check plugin structure,
# so they skip that part. A case that needs it runs this with HOOK_TESTS=run.
run_validate() {
  local plugins_dir="$1" marketplace="$2"
  HOOK_TESTS="${HOOK_TESTS:-skip}" PLUGINS_DIR="$plugins_dir" MARKETPLACE_JSON="$marketplace" \
    bash "$CI_DIR/validate-plugins.sh" 2>&1
}

# Test 1: valid plugin passes
T=$(mktemp -d)
make_plugin "$T" "valid-plugin"
out=$(run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 0 $rc "valid plugin exits 0"
assert_no_output "ci/hook-tests/run.sh" "$out" "a structure case does not repeat the hook suite"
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
out=$(HOOK_TESTS=run run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 1 $rc "a failing helper test exits 1 even when its file is not executable"
assert_output "planted failure" "$out" "the non-executable helper test actually ran"
# The run prints how long each test file took, and it does so when a test fails,
# because a slow suite matters most when the run is already red.
assert_output "Test time by file" "$out" "the run prints a test-time summary even when a test fails"
assert_output "valid-plugin/scripts/tests/planted-test.sh" "$out" "the summary names the helper test by its path under the plugins directory"
# HOOK_TESTS=skip is what the other cases rely on. If it stopped skipping, they would
# be slow again without a failure, so this case holds it to its word.
out=$(HOOK_TESTS=skip run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 0 $rc "HOOK_TESTS=skip runs no helper test, so the planted failure does not fail the run"
assert_no_output "planted failure" "$out" "the planted helper test did not run under skip"
rm -rf "$T"

# Test 12: a Codex manifest must carry the Claude manifest version
T=$(mktemp -d)
make_plugin "$T" "valid-plugin"
mkdir -p "$T/valid-plugin/.codex-plugin"
echo '{"name":"valid-plugin","version":"1.0.0","description":"d"}' > "$T/valid-plugin/.codex-plugin/plugin.json"
out=$(run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 0 $rc "a Codex manifest with the same version passes"
echo '{"name":"valid-plugin","version":"0.9.0","description":"d"}' > "$T/valid-plugin/.codex-plugin/plugin.json"
out=$(run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 1 $rc "a Codex manifest with another version exits 1"
assert_output "codex-plugin/plugin.json version '0.9.0'" "$out" "the Codex mismatch message names both versions"
rm -rf "$T"

# Test 13: every ci/test/*-test.sh file must be named in the CI workflow, and the
# workflow must name no file that is missing. ci/gate.sh expands the glob, so a new
# self-test would otherwise run locally and never in CI.
T=$(mktemp -d); F=$(mktemp -d)
make_plugin "$T" "valid-plugin"
mkdir -p "$F/selftests"
touch "$F/selftests/a-test.sh" "$F/selftests/b-test.sh"
printf '        run: |\n          bash ci/test/a-test.sh\n          bash ci/test/b-test.sh\n' > "$F/ci.yml"
out=$(CI_SELFTEST_DIR="$F/selftests" CI_WORKFLOW="$F/ci.yml" run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 0 $rc "a workflow that names every self-test passes"
touch "$F/selftests/c-test.sh"
out=$(CI_SELFTEST_DIR="$F/selftests" CI_WORKFLOW="$F/ci.yml" run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 1 $rc "a self-test that the workflow omits exits 1"
assert_output "ci/test/c-test.sh is not named in" "$out" "the message names the omitted self-test"
rm "$F/selftests/c-test.sh"; rm "$F/selftests/b-test.sh"
out=$(CI_SELFTEST_DIR="$F/selftests" CI_WORKFLOW="$F/ci.yml" run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 1 $rc "a workflow line for a missing self-test exits 1"
assert_output "ci/test/b-test.sh, which does not exist" "$out" "the message names the stale workflow entry"
rm -rf "$T" "$F"

# Test 14: the test files run in a pool. VALIDATE_JOBS sets its size, and 1 runs them
# one at a time. Two planted tests each wait for the other's marker file, so they pass
# only when they run at the same time. No case here measures wall-clock time.
T=$(mktemp -d); S=$(mktemp -d)
make_plugin "$T" "valid-plugin"
mkdir -p "$T/valid-plugin/scripts/tests"
plant_peer() {
  local me="$1" peer="$2"
  cat > "$T/valid-plugin/scripts/tests/$me-test.sh" <<STUB
#!/bin/bash
echo "$me output"
touch "$S/$me"
for _ in \$(seq 1 50); do [ -e "$S/$peer" ] && exit 0; sleep 0.1; done
echo "FAIL: $me never saw $peer"
exit 1
STUB
}
plant_peer a b; plant_peer b a
printf 'valid-plugin/scripts/tests/a-test.sh\nvalid-plugin/scripts/tests/b-test.sh\n' > "$S/only"
out=$(VALIDATE_ONLY_FILE="$S/only" VALIDATE_JOBS=2 HOOK_TESTS=run run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 0 $rc "two test files run at the same time with VALIDATE_JOBS=2"
a_line=$(echo "$out" | grep -n "a output" | cut -d: -f1); b_line=$(echo "$out" | grep -n "b output" | cut -d: -f1)
if [[ -n "$a_line" && -n "$b_line" && "$a_line" -lt "$b_line" ]]; then
  echo "PASS: the logs print in name order"; ((PASS++)) || true
else
  echo "FAIL: the logs print in name order (a at '$a_line', b at '$b_line')"; ((FAIL++)) || true
fi
assert_output "Wall time" "$out" "the summary prints the wall time beside the total"
rm -f "$S/a" "$S/b"
out=$(VALIDATE_ONLY_FILE="$S/only" VALIDATE_JOBS=1 HOOK_TESTS=run run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 1 $rc "VALIDATE_JOBS=1 runs one test file at a time"
assert_output "FAIL: a never saw b" "$out" "a failing pool test prints its log"

# Test 15: VALIDATE_ONLY_FILE runs only the test files that it names.
printf '#!/bin/bash\necho "FAIL: c ran"\nexit 1\n' > "$T/valid-plugin/scripts/tests/c-test.sh"
rm -f "$S/a" "$S/b"
out=$(VALIDATE_ONLY_FILE="$S/only" VALIDATE_JOBS=2 HOOK_TESTS=run run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 0 $rc "a test file that VALIDATE_ONLY_FILE omits does not run"
assert_no_output "FAIL: c ran" "$out" "the omitted test printed nothing"
assert_output "2 test files not selected" "$out" "the run says how many test files it skipped"

# Test 16: a test file in VALIDATE_SERIAL_LIST runs alone, after the pool.
printf '#!/bin/bash\necho "serial output"\n' > "$T/valid-plugin/scripts/tests/0serial-test.sh"
printf 'valid-plugin/scripts/tests/0serial-test.sh\n' >> "$S/only"
printf '# comment\nvalid-plugin/scripts/tests/0serial-test.sh\n' > "$S/serial"
rm -f "$S/a" "$S/b"
out=$(VALIDATE_SERIAL_LIST="$S/serial" VALIDATE_ONLY_FILE="$S/only" VALIDATE_JOBS=2 HOOK_TESTS=run run_validate "$T" "$T/marketplace.json"); rc=$?
assert_exit 0 $rc "a serial test file runs and passes"
s_line=$(echo "$out" | grep -n "serial output" | cut -d: -f1); b_line=$(echo "$out" | grep -n "b output" | cut -d: -f1)
if [[ -n "$s_line" && -n "$b_line" && "$s_line" -gt "$b_line" ]]; then
  echo "PASS: a serial test file runs after the pool, though its name sorts first"; ((PASS++)) || true
else
  echo "FAIL: a serial test file runs after the pool (serial at '$s_line', b at '$b_line')"; ((FAIL++)) || true
fi
rm -rf "$T" "$S"

# Test 17: every entry in the real serial list names a test file that exists.
REPO_ROOT="$(cd "$CI_DIR/.." && pwd)"
missing=""
while IFS= read -r entry; do
  [[ -z "$entry" || "$entry" == \#* ]] && continue
  case "$entry" in
    ci/*) [[ -f "$REPO_ROOT/$entry" ]] || missing="$missing $entry" ;;
    *) [[ -f "$REPO_ROOT/plugins/$entry" ]] || missing="$missing $entry" ;;
  esac
done < "$CI_DIR/serial-tests.txt"
if [[ -f "$CI_DIR/serial-tests.txt" && -z "$missing" ]]; then
  echo "PASS: every entry in ci/serial-tests.txt names a test file"; ((PASS++)) || true
else
  echo "FAIL: ci/serial-tests.txt is missing, or names missing files:$missing"; ((FAIL++)) || true
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
