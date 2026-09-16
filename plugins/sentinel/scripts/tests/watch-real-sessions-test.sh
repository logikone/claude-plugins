#!/usr/bin/env bash
# Unit tests for scripts/watch-real-sessions.sh — the poll-based new-session
# detector. The invariant that matters most: a transient list-sessions.sh
# failure must never wipe $seen and cause an already-announced session to
# be re-emitted.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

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

# Builds a scratch copy of scripts/ with list-sessions.sh replaced by a
# stub, so the loop under test never shells out to the real `claude`
# binary. $1 is the stub body.
new_sandbox() {
  WORK=$(mktemp -d)
  cp "$PLUGIN_DIR/watch-real-sessions.sh" "$PLUGIN_DIR/skip-session.sh" "$PLUGIN_DIR/skip-pattern.sh" "$WORK/"
  cat > "$WORK/list-sessions.sh" <<EOF
#!/usr/bin/env bash
$1
EOF
  chmod +x "$WORK/list-sessions.sh"
}

# --- a transient failure does not re-emit an already-seen session -----------

new_sandbox '
count_file="$(dirname "$0")/count"
n=$(cat "$count_file" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" > "$count_file"
# Every 2nd call fails outright — simulates a transient claude-agents hiccup.
if [ $((n % 2)) -eq 0 ]; then
  exit 1
fi
echo '"'"'[{"pid":1,"cwd":"/some/real/repo","kind":"background","startedAt":1,"sessionId":"stable-session","name":"DEMO-1","status":"busy"}]'"'"'
'

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout 2 bash "$WORK/watch-real-sessions.sh" 2>/dev/null)
lines=$(printf '%s\n' "$out" | grep -c "stable-session" || true)
assert_eq "1" "$lines" "a stable session is emitted exactly once despite alternating fetch failures"
rm -rf "$WORK"

# --- a genuinely new session after a run of failures still gets emitted -----

new_sandbox '
count_file="$(dirname "$0")/count"
n=$(cat "$count_file" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" > "$count_file"
if [ "$n" -le 2 ]; then
  exit 1
fi
echo '"'"'[{"pid":2,"cwd":"/some/real/repo","kind":"background","startedAt":2,"sessionId":"late-session","name":"DEMO-2","status":"busy"}]'"'"'
'

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout 2 bash "$WORK/watch-real-sessions.sh" 2>/dev/null)
lines=$(printf '%s\n' "$out" | grep -c "late-session" || true)
assert_eq "1" "$lines" "a session that only appears after early failures is still caught, exactly once"
rm -rf "$WORK"

# --- ephemeral sessions are still filtered -----------------------------------

new_sandbox '
echo '"'"'[{"pid":3,"cwd":"/Users/dev/.claude-mem/observer-sessions/1","kind":"interactive","startedAt":3,"sessionId":"observer-session","name":"1234-ab","status":"idle"}]'"'"'
'

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout 1 bash "$WORK/watch-real-sessions.sh" 2>/dev/null)
assert_eq "" "$out" "an ephemeral observer session is never emitted"
rm -rf "$WORK"

# --- seeding $seen from a known-sessions file skips an already-known session -

new_sandbox '
echo '"'"'[{"pid":4,"cwd":"/some/real/repo","kind":"background","startedAt":4,"sessionId":"already-known","name":"DEMO-4","status":"busy"}]'"'"'
'
echo '["already-known"]' > "$WORK/known.json"

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout 1 bash "$WORK/watch-real-sessions.sh" "$WORK/known.json" 2>/dev/null)
assert_eq "" "$out" "a session already in the known-sessions file is not re-emitted on a fresh start"
rm -rf "$WORK"

# --- a session missing from the known-sessions file is still emitted --------

new_sandbox '
echo '"'"'[{"pid":5,"cwd":"/some/real/repo","kind":"background","startedAt":5,"sessionId":"not-yet-known","name":"DEMO-5","status":"busy"}]'"'"'
'
echo '["already-known"]' > "$WORK/known.json"

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout 1 bash "$WORK/watch-real-sessions.sh" "$WORK/known.json" 2>/dev/null)
lines=$(printf '%s\n' "$out" | grep -c "not-yet-known" || true)
assert_eq "1" "$lines" "a session absent from the known-sessions file is still emitted"
rm -rf "$WORK"

# --- a session that drops out of one poll and reappears is not re-emitted --

new_sandbox '
count_file="$(dirname "$0")/count"
n=$(cat "$count_file" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" > "$count_file"
# Poll 2 shows a listing gap for this still-live, resumed session (new pid,
# same sessionId) — simulates the restart-around-resume window.
if [ "$n" -eq 2 ]; then
  echo "[]"
else
  echo '"'"'[{"pid":9,"cwd":"/some/real/repo","kind":"background","startedAt":9,"sessionId":"flaky-session","name":"DEMO-9","status":"busy"}]'"'"'
fi
'

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout 2 bash "$WORK/watch-real-sessions.sh" 2>/dev/null)
lines=$(printf '%s\n' "$out" | grep -c "flaky-session" || true)
assert_eq "1" "$lines" "a session that drops out of one poll and reappears is emitted only once"
rm -rf "$WORK"

# --- known-sessions file is kept in sync with $seen after each poll ---------

new_sandbox '
echo '"'"'[{"pid":6,"cwd":"/some/real/repo","kind":"background","startedAt":6,"sessionId":"fresh-session","name":"DEMO-6","status":"busy"}]'"'"'
'
echo '[]' > "$WORK/known.json"

SENTINEL_POLL_INTERVAL=0.2 timeout 1 bash "$WORK/watch-real-sessions.sh" "$WORK/known.json" >/dev/null 2>&1 || true
persisted=$(jq -c 'select(type == "array")' "$WORK/known.json" 2>/dev/null)
lines=$(printf '%s\n' "$persisted" | grep -c "fresh-session" || true)
assert_eq "1" "$lines" "the known-sessions file picks up a newly-seen session after a poll"
rm -rf "$WORK"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
