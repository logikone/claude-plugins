#!/usr/bin/env bash
# Self-test for ci/bump.sh. Each case runs in a throwaway copy of two plugins.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CI_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

PASS=0
FAIL=0

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

# setup_tree: print a temp dir with plugins/alpha 1.2.3, plugins/alpha-two 0.1.0,
# and a marketplace.json that lists both. The alpha manifest is compact on purpose:
# jq would reformat it, and the script must not.
setup_tree() {
  local d; d=$(mktemp -d)
  mkdir -p "$d/plugins/alpha/.claude-plugin" "$d/plugins/alpha-two/.claude-plugin" "$d/.claude-plugin"
  cat > "$d/plugins/alpha/.claude-plugin/plugin.json" <<'JSON'
{
  "name": "alpha",
  "version": "1.2.3",
  "description": "first",
  "author": {"name": "T", "email": "t@t.com"},
  "keywords": ["a", "b"]
}
JSON
  cat > "$d/plugins/alpha-two/.claude-plugin/plugin.json" <<'JSON'
{
  "name": "alpha-two",
  "version": "0.1.0",
  "description": "second",
  "author": {
    "name": "T",
    "email": "t@t.com"
  }
}
JSON
  cat > "$d/.claude-plugin/marketplace.json" <<'JSON'
{
  "name": "test",
  "plugins": [
    {
      "name": "alpha-two",
      "source": "./plugins/alpha-two",
      "version": "0.1.0"
    },
    {
      "name": "alpha",
      "source": "./plugins/alpha",
      "version": "1.2.3"
    }
  ]
}
JSON
  echo "$d"
}

# run_bump DIR ARGS...: print "<exit code>" after the run, and keep the output in DIR/out.
run_bump() {
  local d="$1"; shift
  PLUGINS_DIR="$d/plugins" MARKETPLACE_JSON="$d/.claude-plugin/marketplace.json" \
    bash "$CI_DIR/bump.sh" "$@" > "$d/out" 2>&1
  echo $?
}

plugin_version() { jq -r '.version' "$1/plugins/$2/.claude-plugin/plugin.json"; }
market_version() { jq -r --arg n "$2" '.plugins[] | select(.name == $n) | .version' "$1/.claude-plugin/marketplace.json"; }

# Case 1: patch bump writes both files.
D=$(setup_tree)
rc=$(run_bump "$D" alpha patch)
assert_eq "0" "$rc" "patch bump exits 0"
assert_eq "1.2.4" "$(plugin_version "$D" alpha)" "patch bump updates plugin.json"
assert_eq "1.2.4" "$(market_version "$D" alpha)" "patch bump updates marketplace.json"
assert_eq "0.1.0" "$(market_version "$D" alpha-two)" "patch bump leaves the other marketplace entry"
rm -rf "$D"

# Case 2: minor and major reset the lower fields.
D=$(setup_tree)
run_bump "$D" alpha minor > /dev/null
assert_eq "1.3.0" "$(plugin_version "$D" alpha)" "minor bump resets patch"
run_bump "$D" alpha major > /dev/null
assert_eq "2.0.0" "$(plugin_version "$D" alpha)" "major bump resets minor and patch"
assert_eq "2.0.0" "$(market_version "$D" alpha)" "major bump reaches marketplace.json"
rm -rf "$D"

# Case 3: a name that is a prefix of another name hits only its own entry.
D=$(setup_tree)
run_bump "$D" alpha-two patch > /dev/null
assert_eq "0.1.1" "$(plugin_version "$D" alpha-two)" "hyphenated plugin bumps in plugin.json"
assert_eq "0.1.1" "$(market_version "$D" alpha-two)" "hyphenated plugin bumps in marketplace.json"
assert_eq "1.2.3" "$(market_version "$D" alpha)" "prefix plugin entry stays at its version"
rm -rf "$D"

# Case 4: no byte changes except the version line.
D=$(setup_tree)
cp "$D/plugins/alpha/.claude-plugin/plugin.json" "$D/before-plugin"
cp "$D/.claude-plugin/marketplace.json" "$D/before-market"
run_bump "$D" alpha patch > /dev/null
changed=$(diff "$D/before-plugin" "$D/plugins/alpha/.claude-plugin/plugin.json" | grep -c '^[<>]')
assert_eq "2" "$changed" "plugin.json differs on one line only"
changed=$(diff "$D/before-market" "$D/.claude-plugin/marketplace.json" | grep -c '^[<>]')
assert_eq "2" "$changed" "marketplace.json differs on one line only"
rm -rf "$D"

# Case 5: explicit version.
D=$(setup_tree)
rc=$(run_bump "$D" alpha 1.5.0)
assert_eq "0" "$rc" "explicit greater version exits 0"
assert_eq "1.5.0" "$(plugin_version "$D" alpha)" "explicit version lands in plugin.json"
rc=$(run_bump "$D" alpha 1.5.0)
assert_eq "1" "$rc" "explicit equal version exits 1"
rc=$(run_bump "$D" alpha 1.4.9)
assert_eq "1" "$rc" "explicit lower version exits 1"
assert_eq "1.5.0" "$(market_version "$D" alpha)" "a refused bump writes nothing"
rm -rf "$D"

# Case 6: --dry-run writes nothing and prints the result.
D=$(setup_tree)
rc=$(run_bump "$D" alpha patch --dry-run)
assert_eq "0" "$rc" "dry run exits 0"
assert_eq "1.2.3" "$(plugin_version "$D" alpha)" "dry run leaves plugin.json"
assert_eq "1.2.3" "$(market_version "$D" alpha)" "dry run leaves marketplace.json"
grep -q '1.2.3 -> 1.2.4' "$D/out" && r=found || r=missing
assert_eq "found" "$r" "dry run prints the new version"
rm -rf "$D"

# Case 7: refusals.
D=$(setup_tree)
rc=$(run_bump "$D" missing patch)
assert_eq "1" "$rc" "unknown plugin exits 1"
jq '.plugins[1].version = "9.9.9"' "$D/.claude-plugin/marketplace.json" > "$D/m.json" && mv "$D/m.json" "$D/.claude-plugin/marketplace.json"
rc=$(run_bump "$D" alpha patch)
assert_eq "1" "$rc" "drift between the two files exits 1"
assert_eq "1.2.3" "$(plugin_version "$D" alpha)" "drift refusal writes nothing"
rm -rf "$D"

# Case 8: usage errors.
D=$(setup_tree)
rc=$(run_bump "$D")
assert_eq "2" "$rc" "no arguments exits 2"
rc=$(run_bump "$D" alpha)
assert_eq "2" "$rc" "missing bump kind exits 2"
rc=$(run_bump "$D" alpha bogus)
assert_eq "2" "$rc" "bad bump kind exits 2"
rc=$(run_bump "$D" alpha patch --nope)
assert_eq "2" "$rc" "unknown flag exits 2"
rm -rf "$D"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
