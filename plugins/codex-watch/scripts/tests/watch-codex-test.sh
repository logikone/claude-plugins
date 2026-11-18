#!/usr/bin/env bash
set -eu
set -o pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
watcher="$here/../watch-codex.sh"
tmp=$(mktemp -d)
export STUB_DIR="$tmp/stub" CODEX_WATCH_DIR="$tmp/state with spaces"
export CLAUDE_PLUGIN_DATA="$tmp/plugin data" CODEX_COMPANION="$here/fake-companion.sh"
export CLAUDE_CONFIG_DIR="$tmp/config" CLAUDE_CODE_SESSION_ID=test-session
export PATH="$tmp/bin:$PATH"
out="$tmp/events"
watch_pid=''
probe_pid=''
PASS=0
FAIL=0
cleanup() {
  for pid in $probe_pid $watch_pid; do
    kill -TERM "$pid" 2>/dev/null || :
    wait "$pid" 2>/dev/null || :
  done
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

assert_eq() {
  if [[ $1 == "$2" ]]; then
    echo "PASS: $3"; PASS=$((PASS + 1))
  else
    echo "FAIL: $3 (expected '$1', got '$2')"; FAIL=$((FAIL + 1))
  fi
}
mkdir -p "$STUB_DIR" "$tmp/bin" "$tmp/home"
# Only the test advances the clock. Record each sleep independently of status calls.
cat > "$tmp/bin/sleep" <<'SH'
#!/usr/bin/env bash
echo "$$ $1 $(cat "$STUB_DIR/n")" >> "$STUB_DIR/sleeps"
exec /bin/sleep 20
SH
cat > "$tmp/bin/claude" <<'SH'
#!/usr/bin/env bash
[[ "$*" == 'plugin list --json' ]] && cat "$STUB_DIR/plugins.json"
SH
cat > "$tmp/bin/node" <<'SH'
#!/usr/bin/env bash
echo "$1" >> "$STUB_DIR/node-calls"
exec /bin/bash "$@"
SH
chmod +x "$tmp/bin/"*
run_watcher() { exec env HOME="$tmp/home" "$watcher"; }

# Bound every wait, including checks for an instance that should exit on its own.
deadline=$((SECONDS + 20))
until_ready() {
  until "$@"; do
    if (( SECONDS >= deadline )); then
      echo "FAIL: timed out waiting for $*" >&2
      cat "$out" >&2
      exit 1
    fi
    /bin/sleep 0.02
  done
}
exited() { ! kill -0 "$1" 2>/dev/null; }
probe() {
  run_watcher > "$tmp/probe" 2>&1 & probe_pid=$!
  until_ready exited "$probe_pid"
  rc=0; wait "$probe_pid" || rc=$?
  probe_pid=''
}
stop_watcher() {
  kill -TERM "$watch_pid"
  rc=0; wait "$watch_pid" || rc=$?
  assert_eq 143 "$rc" "SIGTERM stops watcher $watch_pid"
  assert_eq gone "$(exited "$watch_pid" && echo gone)" "watcher $watch_pid exits"
  watch_pid=''
}
sleep_at() { awk -v n="$1" 'NR == n { print $1 }' "$STUB_DIR/sleeps"; }
poll_finished() { [[ -f "$STUB_DIR/sleeps" && -n $(sleep_at "$1") ]]; }
advance() { kill -TERM "$(sleep_at "$1")"; until_ready poll_finished "$(($1 + 1))"; }
count() { grep -Fxc -- "$1" "$out" || :; }
: > "$out"

echo '[]' > "$STUB_DIR/plugins.json"
CODEX_COMPANION='' probe
assert_eq 0 "$rc" "missing plugin exits 0"
assert_eq 0 "$(wc -c < "$tmp/probe" | tr -d ' ')" "missing plugin is silent on both streams"

cache="$tmp/home/.claude/plugins/cache/openai-codex/codex/1"
mkdir -p "$cache/scripts"
touch "$cache/scripts/codex-companion.mjs"
jq -nc --arg root "$cache" '[{id:"codex@openai-codex",enabled:false,installPath:$root}]' > "$STUB_DIR/plugins.json"
CODEX_COMPANION='' probe
assert_eq 0 "$rc" "disabled plugin exits 0 with a cached companion"
assert_eq '' "$(cat "$tmp/probe")" "disabled plugin is silent"
CODEX_COMPANION="$tmp/missing" probe
assert_eq 0 "$rc" "missing companion exits 0"
assert_eq '' "$(cat "$tmp/probe")" "missing companion is silent"
assert_eq absent "$(test ! -f "$STUB_DIR/node-calls" && echo absent)" "discovery never starts a cached companion"

# Seed the lock with the PID of a process that has exited.
true & dead=$!; wait "$dead"
echo "$dead" > "$CODEX_WATCH_DIR.lock"
run_watcher > "$out" 2>&1 & watch_pid=$!
until_ready poll_finished 1
assert_eq "$watch_pid" "$(cat "$CODEX_WATCH_DIR.lock")" "the watcher replaces a stale lock"
assert_eq $'CODEX WATCH: polling every 15s, this session\nCODEX RUNNING: A rescue write "implement"' "$(cat "$out")" "the first poll reports only the running job"
assert_eq $'Z\tcompleted' "$(grep '^Z' "$CODEX_WATCH_DIR/seen.tsv")" "the first poll records the finished job"
probe
assert_eq 3 "$rc" "a second instance exits 3"
assert_eq "CODEX WATCHER SKIPPED: already running (pid $watch_pid)" "$(cat "$tmp/probe")" "the second instance reports the lock holder"

rm -rf "$CODEX_WATCH_DIR"
probe
assert_eq 3 "$rc" "removing state preserves the active lock"
assert_eq "CODEX WATCHER SKIPPED: already running (pid $watch_pid)" "$(cat "$tmp/probe")" "the live PID still owns the lock"

for ((poll=1; poll<=12; poll++)); do
  advance "$poll"
  if (( poll == 8 )); then
    assert_eq 0 "$(count 'CODEX WATCHER DEGRADED: 5 consecutive status failures')" "four failures produce no warning"
  elif (( poll == 9 )); then
    assert_eq 1 "$(count 'CODEX WATCHER DEGRADED: 5 consecutive status failures')" "the fifth failure produces a warning"
  fi
done
assert_eq 1 "$(count 'CODEX RUNNING: A rescue write "implement"')" "a running job produces one event"
summary='line one line two 01234567890123456789012345678901234567890123456789012345678901'
assert_eq 1 "$(count "CODEX RUNNING: B review read-only \"$summary\"")" "the watcher flattens the summary and keeps 80 characters"
assert_eq 1 "$(count 'CODEX DONE: A in 7s "implement" — /codex:result A')" "completion includes the duration and result hint"
assert_eq 1 "$(count 'CODEX FAILED: B (failed) in 2s "review" — /codex:result B')" "a failed job reports its status"
assert_eq 1 "$(count 'CODEX FAILED: X (cancelled) in ? "" — /codex:result X')" "a cancelled job reports its status"
assert_eq 1 "$(count 'CODEX DONE: C in 4s "quick" — /codex:result C')" "a job that finishes between polls produces one event"
assert_eq 1 "$(count 'CODEX STALLED: D no update for 10 min (phase: review)')" "a stalled job produces one event"
assert_eq 1 "$(count 'CODEX WATCHER DEGRADED: 5 consecutive status failures')" "six failures produce one warning"
assert_eq 1 "$(count 'CODEX WATCHER RECOVERED: status reachable again')" "recovery produces one event"
assert_eq 12 "$(awk 'END {print NR}' "$out")" "each notification occupies one line"
assert_eq 13 "$(awk 'END {print NR}' "$STUB_DIR/sleeps")" "the clock records 13 polls"
assert_eq 0 "$(awk '$3 != NR || $2 != 15 {bad++} END {print bad+0}' "$STUB_DIR/sleeps")" "each 15-second sleep follows exactly one new status call"
assert_eq 13 "$(grep -Fxc 'status --json' "$STUB_DIR/calls")" "each poll calls status once"
assert_eq 13 "$(awk 'END {print NR}' "$STUB_DIR/calls")" "the watcher makes no extra calls"

child=$(sleep_at 13)
stop_watcher
assert_eq gone "$(exited "$child" && echo gone)" "SIGTERM reaps the sleep child"
assert_eq gone "$(test ! -e "$CODEX_WATCH_DIR.lock" && echo gone)" "SIGTERM removes the lock"

# Stop the watcher while the companion is still in the status call.
touch "$STUB_DIR/block"
export CLAUDE_PLUGIN_ROOT="$tmp/plugin with spaces"
ln -s "$(cd "$here/../.." && pwd)" "$CLAUDE_PLUGIN_ROOT"
monitor=$(jq -er '.[0].command' "$CLAUDE_PLUGIN_ROOT/monitors/monitors.json")
cat > "$cache/scripts/codex-companion.mjs" <<'SH'
#!/usr/bin/env bash
exec "$STUB_COMPANION" "$@"
SH
jq -nc --arg root "$cache" '[{id:"codex@openai-codex",enabled:true,installPath:$root}]' > "$STUB_DIR/plugins.json"
env HOME="$tmp/home" CODEX_WATCH_DIR='' CODEX_COMPANION='' STUB_COMPANION="$CODEX_COMPANION" \
  /bin/sh -c "exec $monitor" > "$out" 2>&1 & watch_pid=$!
until_ready test -s "$STUB_DIR/blocked-pid"
child=$(cat "$STUB_DIR/blocked-pid")
assert_eq "$cache/scripts/codex-companion.mjs" "$(cat "$STUB_DIR/node-calls")" "the declared monitor finds the enabled companion"
mkdir "$tmp/peer"
touch "$tmp/peer/block"
STUB_DIR="$tmp/peer" CLAUDE_CODE_SESSION_ID=peer CODEX_WATCH_DIR='' run_watcher > "$tmp/peer/events" 2>&1 & probe_pid=$!
until_ready test -s "$tmp/peer/blocked-pid"
assert_eq "$probe_pid" "$(cat "$CLAUDE_PLUGIN_DATA.peer.lock")" "two Claude sessions can monitor jobs at the same time"
peer_child=$(cat "$tmp/peer/blocked-pid")
kill -TERM "$probe_pid"
peer_rc=0; wait "$probe_pid" || peer_rc=$?
probe_pid=''
assert_eq 143 "$peer_rc" "SIGTERM stops the second session monitor"
assert_eq gone "$(exited "$peer_child" && echo gone)" "the second session also reaps its child"
assert_eq present "$(test -d "$CLAUDE_PLUGIN_DATA/session-test-session" && echo present)" "the monitor uses the plugin data directory"
stop_watcher
assert_eq gone "$(exited "$child" && echo gone)" "SIGTERM reaps the companion child"
assert_eq gone "$(test ! -e "$CLAUDE_PLUGIN_DATA.test-session.lock" && echo gone)" "SIGTERM releases the session lock"

echo "$PASS passed, $FAIL failed"
(( FAIL == 0 ))
