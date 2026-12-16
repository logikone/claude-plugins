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

# Every window below is a fixed span of wall-clock time. A busy machine stretches
# each poll, so a fixed window can close before the first poll ends. Time five jq
# calls, the unit of work in one poll, and stretch every window by the result. A
# quiet machine measures a factor of 1, and the windows stay as written.
calibrate_factor() {
  local t0 t1 i f
  t0=$(python3 -c 'import time; print(int(time.time()*1000))')
  for i in 1 2 3 4 5; do jq -n 1 >/dev/null; done
  t1=$(python3 -c 'import time; print(int(time.time()*1000))')
  f=$((1 + (t1 - t0) / 150))
  [ "$f" -gt 20 ] && f=20
  echo "$f"
}
LOAD_FACTOR=$(calibrate_factor)

# scaled SECONDS prints SECONDS stretched by LOAD_FACTOR.
scaled() { awk -v s="$1" -v f="$LOAD_FACTOR" 'BEGIN { print s * f }'; }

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

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 2)" bash "$WORK/watch-real-sessions.sh" 2>/dev/null)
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

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 2)" bash "$WORK/watch-real-sessions.sh" 2>/dev/null)
lines=$(printf '%s\n' "$out" | grep -c "late-session" || true)
assert_eq "1" "$lines" "a session that only appears after early failures is still caught, exactly once"
rm -rf "$WORK"

# --- ephemeral sessions are still filtered -----------------------------------

new_sandbox '
echo '"'"'[{"pid":3,"cwd":"/Users/dev/.claude-mem/observer-sessions/1","kind":"interactive","startedAt":3,"sessionId":"observer-session","name":"1234-ab","status":"idle"}]'"'"'
'

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 1)" bash "$WORK/watch-real-sessions.sh" 2>/dev/null)
assert_eq "" "$out" "an ephemeral observer session is never emitted"
rm -rf "$WORK"

# --- seeding $seen from a known-sessions file skips an already-known session -

new_sandbox '
echo '"'"'[{"pid":4,"cwd":"/some/real/repo","kind":"background","startedAt":4,"sessionId":"already-known","name":"DEMO-4","status":"busy"}]'"'"'
'
echo '["already-known"]' > "$WORK/known.json"

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 1)" bash "$WORK/watch-real-sessions.sh" "$WORK/known.json" 2>/dev/null)
assert_eq "" "$out" "a session already in the known-sessions file is not re-emitted on a fresh start"
rm -rf "$WORK"

# --- a session missing from the known-sessions file is still emitted --------

new_sandbox '
echo '"'"'[{"pid":5,"cwd":"/some/real/repo","kind":"background","startedAt":5,"sessionId":"not-yet-known","name":"DEMO-5","status":"busy"}]'"'"'
'
echo '["already-known"]' > "$WORK/known.json"

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 1)" bash "$WORK/watch-real-sessions.sh" "$WORK/known.json" 2>/dev/null)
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

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 2)" bash "$WORK/watch-real-sessions.sh" 2>/dev/null)
lines=$(printf '%s\n' "$out" | grep -c "flaky-session" || true)
assert_eq "1" "$lines" "a session that drops out of one poll and reappears is emitted only once"
rm -rf "$WORK"

# --- known-sessions file is kept in sync with $seen after each poll ---------

new_sandbox '
echo '"'"'[{"pid":6,"cwd":"/some/real/repo","kind":"background","startedAt":6,"sessionId":"fresh-session","name":"DEMO-6","status":"busy"}]'"'"'
'
echo '[]' > "$WORK/known.json"

SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 1)" bash "$WORK/watch-real-sessions.sh" "$WORK/known.json" >/dev/null 2>&1 || true
persisted=$(jq -c 'select(type == "array")' "$WORK/known.json" 2>/dev/null)
lines=$(printf '%s\n' "$persisted" | grep -c "fresh-session" || true)
assert_eq "1" "$lines" "the known-sessions file picks up a newly-seen session after a poll"
rm -rf "$WORK"

# --- a second instance on the same known-sessions file exits, doesn't double-poll --

new_sandbox '
echo '"'"'[{"pid":7,"cwd":"/some/real/repo","kind":"background","startedAt":7,"sessionId":"locked-session","name":"DEMO-7","status":"busy"}]'"'"'
'
echo '[]' > "$WORK/known.json"

SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 2)" bash "$WORK/watch-real-sessions.sh" "$WORK/known.json" >/dev/null 2>&1 &
first_pid=$!
# Give the first instance time to acquire the lock before starting the second.
for _ in $(seq 1 $((5 * LOAD_FACTOR))); do
  [ -d "$WORK/known.json.lock" ] && break
  sleep 0.1
done
second_out=$(SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 1)" bash "$WORK/watch-real-sessions.sh" "$WORK/known.json" 2>/dev/null)
second_status=$?
wait "$first_pid" 2>/dev/null || true
assert_eq "" "$second_out" "a second instance on a live known-sessions file emits nothing"
assert_eq "0" "$second_status" "a second instance on a live known-sessions file exits cleanly rather than double-polling"
rm -rf "$WORK"

# --- the lock is released after the process holding it ends -----------------

new_sandbox '
echo '"'"'[{"pid":8,"cwd":"/some/real/repo","kind":"background","startedAt":8,"sessionId":"unlocked-session","name":"DEMO-8","status":"busy"}]'"'"'
'
echo '[]' > "$WORK/known.json"

SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 1)" bash "$WORK/watch-real-sessions.sh" "$WORK/known.json" >/dev/null 2>&1
assert_eq "0" "$([ -d "$WORK/known.json.lock" ] && echo 1 || echo 0)" "the lock directory is removed once its holder exits"
rm -rf "$WORK"

# --- a lock dir with no pid file (e.g. left by a sandboxed pid write failure) is reclaimed --

new_sandbox '
echo '"'"'[{"pid":10,"cwd":"/some/real/repo","kind":"background","startedAt":10,"sessionId":"reclaimed-session","name":"DEMO-10","status":"busy"}]'"'"'
'
echo '[]' > "$WORK/known.json"
mkdir "$WORK/known.json.lock"

out=$(SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 1)" bash "$WORK/watch-real-sessions.sh" "$WORK/known.json" 2>/dev/null)
lines=$(printf '%s\n' "$out" | grep -c "reclaimed-session" || true)
assert_eq "1" "$lines" "a lock dir with no pid file does not wedge the watch forever"
rm -rf "$WORK"

# --- a live holder still wins when mkdir reports success for an existing dir --
# The uutils mkdir of Ubuntu 26.04 can exit 0 for both of two racing calls. A
# mkdir shim that always exits 0 for an existing directory stands in for it.

new_sandbox '
echo '"'"'[{"pid":11,"cwd":"/some/real/repo","kind":"background","startedAt":11,"sessionId":"shim-session","name":"DEMO-11","status":"busy"}]'"'"'
'
echo '[]' > "$WORK/known.json"
mkdir "$WORK/shimbin"
cat > "$WORK/shimbin/mkdir" <<'EOF'
#!/usr/bin/env bash
[ -d "${!#}" ] && exit 0
exec /bin/mkdir "$@"
EOF
chmod +x "$WORK/shimbin/mkdir"
sleep 30 & holder=$!
mkdir "$WORK/known.json.lock"; printf '%s' "$holder" > "$WORK/known.json.lock/pid"
out=$(PATH="$WORK/shimbin:$PATH" SENTINEL_POLL_INTERVAL=0.2 timeout "$(scaled 1)" bash "$WORK/watch-real-sessions.sh" "$WORK/known.json" 2>/dev/null)
assert_eq "" "$out" "a second instance exits while a live holder has the lock, even when mkdir reports success"
assert_eq "$holder" "$(cat "$WORK/known.json.lock/pid" 2>/dev/null)" "the second instance leaves the lock of the holder"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
rm -rf "$WORK"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
