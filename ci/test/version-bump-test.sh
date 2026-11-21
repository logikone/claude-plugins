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

# Create an isolated git repo with one plugin at version 1.0.0
setup_repo() {
  local tmpdir; tmpdir=$(mktemp -d)
  git -C "$tmpdir" init -q
  git -C "$tmpdir" config user.email "test@test.com"
  git -C "$tmpdir" config user.name "Test"

  mkdir -p "$tmpdir/plugins/my-plugin/.claude-plugin"
  mkdir -p "$tmpdir/plugins/my-plugin/hooks/scripts"
  cat > "$tmpdir/plugins/my-plugin/.claude-plugin/plugin.json" <<'JSON'
{"name":"my-plugin","version":"1.0.0","description":"d","author":{"name":"T","email":"t@t.com"}}
JSON
  echo "#!/usr/bin/env bash" > "$tmpdir/plugins/my-plugin/hooks/scripts/hook.sh"

  git -C "$tmpdir" add .
  git -C "$tmpdir" commit -q -m "initial"
  # Second commit so HEAD~1 resolves cleanly; git diff HEAD~1 HEAD is empty (no changes test)
  git -C "$tmpdir" commit -q --allow-empty -m "baseline"
  echo "$tmpdir"
}

run_check_rc() {
  local repo="$1" strict="${2:-false}"
  # A pull_request run sets GITHUB_EVENT_NAME. The script then diffs against
  # origin/<base>, and the throwaway repo has no origin. Clear both variables
  # so the test behaves the same on a push run and on a pull_request run.
  (cd "$repo" && env -u GITHUB_EVENT_NAME -u GITHUB_BASE_REF \
    STRICT_MODE="$strict" PLUGINS_DIR="$repo/plugins" \
    bash "$CI_DIR/check-version-bumps.sh" >/dev/null 2>&1); echo $?
}

# Test 1: no changes since last commit → exit 0
REPO=$(setup_repo)
rc=$(run_check_rc "$REPO")
assert_exit 0 "$rc" "no changes exits 0"
rm -rf "$REPO"

# Test 2: file changed, version not bumped, non-strict → exit 0 (warn)
REPO=$(setup_repo)
echo "# changed" >> "$REPO/plugins/my-plugin/hooks/scripts/hook.sh"
git -C "$REPO" add . && git -C "$REPO" commit -q -m "change file"
rc=$(run_check_rc "$REPO" "false")
assert_exit 0 "$rc" "file changed, no bump, non-strict exits 0"
rm -rf "$REPO"

# Test 3: file changed, version not bumped, strict → exit 1
REPO=$(setup_repo)
echo "# changed" >> "$REPO/plugins/my-plugin/hooks/scripts/hook.sh"
git -C "$REPO" add . && git -C "$REPO" commit -q -m "change file"
rc=$(run_check_rc "$REPO" "true")
assert_exit 1 "$rc" "file changed, no bump, strict exits 1"
rm -rf "$REPO"

# Test 4: file changed and version bumped → exit 0
REPO=$(setup_repo)
echo "# changed" >> "$REPO/plugins/my-plugin/hooks/scripts/hook.sh"
tmp=$(mktemp)
jq '.version = "1.0.1"' "$REPO/plugins/my-plugin/.claude-plugin/plugin.json" > "$tmp"
mv "$tmp" "$REPO/plugins/my-plugin/.claude-plugin/plugin.json"
git -C "$REPO" add . && git -C "$REPO" commit -q -m "change + bump"
rc=$(run_check_rc "$REPO" "true")
assert_exit 0 "$rc" "file changed + version bumped exits 0"
rm -rf "$REPO"

# Test 5: new plugin added (no base version) → exit 0
REPO=$(setup_repo)
mkdir -p "$REPO/plugins/new-plugin/.claude-plugin"
cat > "$REPO/plugins/new-plugin/.claude-plugin/plugin.json" <<'JSON'
{"name":"new-plugin","version":"0.1.0","description":"d","author":{"name":"T","email":"t@t.com"}}
JSON
git -C "$REPO" add . && git -C "$REPO" commit -q -m "add new plugin"
rc=$(run_check_rc "$REPO" "true")
assert_exit 0 "$rc" "new plugin exits 0"
rm -rf "$REPO"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
