#!/usr/bin/env bash
# Unit tests for scripts/reannounce-targets.sh.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REANNOUNCE="$PLUGIN_DIR/reannounce-targets.sh"

PASS=0
FAIL=0
WORK=""

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

new_root() {
  WORK=$(mktemp -d)
}

new_root

# Stub `claude` and put it first on PATH so list-sessions.sh (which shells
# out to `claude agents --json`) reads fixed data instead of live sessions.
cat > "$WORK/claude" <<'EOF'
#!/usr/bin/env bash
cat <<'JSON'
[
  {"pid": 1, "sessionId": "real-1", "name": "real-one", "cwd": "/work/one", "kind": "background"},
  {"pid": 2, "sessionId": "real-2", "name": "real-two", "cwd": "/work/two", "kind": "background"},
  {"pid": 3, "sessionId": "eph-1", "name": "1612-81", "cwd": "/Users/x/.claude-mem/observer-sessions/1612", "kind": "interactive"},
  {"pid": 4, "sessionId": "unknown-1", "name": "not-in-baseline", "cwd": "/work/three", "kind": "background"}
]
JSON
EOF
chmod +x "$WORK/claude"
export PATH="$WORK:$PATH"

echo '["real-1", "real-2", "eph-1"]' > "$WORK/known.json"

out=$(bash "$REANNOUNCE" "$WORK/known.json")
count=$(jq 'length' <<< "$out")
assert_eq "2" "$count" "only known+real sessions are returned"

names=$(jq -r 'map(.name) | sort | join(",")' <<< "$out")
assert_eq "real-one,real-two" "$names" "ephemeral and not-yet-known sessions are excluded"

missing_out=$(bash "$REANNOUNCE" "$WORK/does-not-exist.json")
assert_eq "[]" "$missing_out" "a missing known-sessions file yields an empty list, not an error"

rm -rf "$WORK"

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
