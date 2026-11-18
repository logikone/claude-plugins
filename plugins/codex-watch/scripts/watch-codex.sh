#!/usr/bin/env bash
# watch-codex.sh — emit one short line per Codex job event, for a persistent Monitor.
#
# Usage: watch-codex.sh [poll-seconds] [--all]
#
#   watch-codex.sh            # jobs of this Claude session, poll every 15 s
#   watch-codex.sh 10         # poll every 10 s
#   watch-codex.sh 15 --all   # every job the companion knows, not only this session
#
# The plugin starts this monitor with each interactive session.
# Fetch a full result with `/codex:result <id>`.
#
# Emits (each line becomes one Monitor notification):
#   CODEX WATCH: polling every <n>s, <scope>        first line
#   CODEX RUNNING: <id> <kind> <write|read-only> "<summary>"   a job seen running (once)
#   CODEX DONE: <id> in <time> "<summary>" — /codex:result <id>
#   CODEX FAILED: <id> (<status>) in <time> "<summary>" — /codex:result <id>
#   CODEX STALLED: <id> no update for <n> min (phase: <phase>)   once per job
#   CODEX WATCHER DEGRADED: <n> consecutive status failures   once per onset
#   CODEX WATCHER RECOVERED: status reachable again
#   CODEX WATCHER SKIPPED: already running (pid <pid>)   then exits 3
#   CODEX WATCHER FAILED: <reason>   then exits 2
#
# Jobs that are already finished when the watcher starts are recorded silently. Set
# CODEX_COMPANION to a script path to override the companion lookup (tests use this).
[[ ${BASH_SOURCE[0]} == "$0" ]] || return 0
set -u
umask 077

find_companion() {
  if [ -n "${CODEX_COMPANION:-}" ]; then printf '%s' "$CODEX_COMPANION"; return; fi
  local root
  root=$(claude plugin list --json 2>/dev/null \
    | jq -r '[.[] | select(.id == "codex@openai-codex" and .enabled == true)] | first | (.readFromFolder // .installPath) // empty' 2>/dev/null)
  if [ -n "$root" ] && [ -f "$root/scripts/codex-companion.mjs" ]; then
    printf '%s' "$root/scripts/codex-companion.mjs"; return
  fi
}

companion=$(find_companion)
[[ -f "$companion" ]] || exit 0

fail() { echo "CODEX WATCHER FAILED: $1"; exit 2; }
poll=15
status_args=(status)
scope_label="this session"
for arg in "$@"; do
  case "$arg" in
    --all) status_args=(status --all); scope_label="all jobs" ;;
    ''|*[!0-9]*) fail "bad argument '$arg'" ;;
    *) poll="$arg" ;;
  esac
done
[ "$poll" -ge 1 ] || fail "poll interval must be at least 1"
command -v jq >/dev/null 2>&1 || fail "jq not found"

case "$companion" in
  *.mjs) command -v node >/dev/null || fail "node not found"; runner=(node "$companion") ;;
  *) [[ -x "$companion" ]] || fail "companion is not executable"; runner=("$companion") ;;
esac

base=${CODEX_WATCH_DIR:-${CLAUDE_PLUGIN_DATA:-$HOME/.claude/codex-watch}}
mkdir -p "$base" || fail "cannot create state directory"
base=$(cd "$base" && pwd -P) || fail "cannot resolve state directory"
if [[ -n ${CODEX_WATCH_DIR:-} ]]; then
  state_dir=$base
  lock="$base.lock"
else
  session=${CLAUDE_CODE_SESSION_ID:-$PPID}
  [[ $session =~ ^[a-zA-Z0-9_-]+$ ]] || fail "invalid session ID"
  state_dir="$base/session-$session"
  lock="$base.$session.lock"
fi

# Keep the PID file beside the data directory so that it survives a data reset.
# The helper serializes the PID check and the write when two watchers start together.
cleanup() {
  local pid
  for pid in $(jobs -p); do kill -TERM "$pid" 2>/dev/null || :; done
  wait
  if [[ -f "$lock" ]] && [[ $(cat "$lock" 2>/dev/null) == "$$" ]]; then
    rm -f "$state_dir/status.json" "$lock"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
perl "$script_dir/take-lock.pl" "$lock" "$$" || {
  rc=$?
  [[ $rc == 3 ]] && exit 3
  fail "cannot take lock"
}

# One row per job: id, status, phase, elapsed, duration, kind, write, age seconds, summary.
rows_filter='
  def f: if . == null or . == "" then "-" else . end;
  if length != 1 or (.[0] | type) != "object" then error("invalid status") else .[0] end
  | ([(.running // [])[], (.recent // [])[], (.latestFinished // empty)] | unique_by(.id))[]
  | select(.id != null and .id != "")
  | [ .id, ((.status // "unknown") | f), ((.phase // "") | f), ((.elapsed // "") | f), ((.duration // "") | f),
      ((.kindLabel // .kind // "job") | f), ((.write // false) | tostring),
      ((.updatedAt // "") | (try (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) catch null)
        | if . == null then -1 else (now - .) | floor end | tostring),
      ((.summary // .title // "") | gsub("[\\n\\r\\t]"; " ") | .[0:80] | "_" + .) ]
  | map(tostring | gsub("[\\n\\r\\t]"; " ")) | join("\t")'

echo "CODEX WATCH: polling every ${poll}s, ${scope_label}"
first=1
fails=0
degraded=0
# Keep event history across polls, even if a job drops out of the recent list.
seen=''
stalled=''
while :; do
  mkdir -p "$state_dir" || fail "cannot create state directory"
  snapshot="$state_dir/status.json"
  "${runner[@]}" "${status_args[@]}" --json > "$snapshot" 2>/dev/null &
  if wait "$!" && rows=$(jq -sr "$rows_filter" "$snapshot" 2>/dev/null); then
    if [[ $degraded == 1 ]]; then echo "CODEX WATCHER RECOVERED: status reachable again"; degraded=0; fi
    fails=0
    while IFS=$'\t' read -r id status phase elapsed duration kind write age summary; do
      [[ -n $id ]] || continue
      prev=$(awk -F'\t' -v id="$id" '$1 == id { last = $2 } END { print last }' <<< "$seen")
      if [[ $prev != "$status" ]]; then
        seen+="$id"$'\t'"$status"$'\n'
      fi
      mode=read-only; [[ $write == true ]] && mode="write"
      summary=${summary#_}
      case "$status" in
        running|queued|starting)
          if [[ -z $prev ]]; then
            echo "CODEX RUNNING: $id $kind $mode \"$summary\""
          elif [[ $age -ge 600 ]] && ! grep -Fxq -- "$id" <<< "$stalled"; then
            stalled+="$id"$'\n'
            [[ $phase == - ]] && phase=unknown
            echo "CODEX STALLED: $id no update for $((age / 60)) min (phase: $phase)"
          fi ;;
        *)
          [[ $first == 0 && $prev != "$status" ]] || continue
          time=$duration; [[ $time == - ]] && time=$elapsed; [[ $time == - ]] && time="?"
          if [[ $status == completed ]]; then event="DONE: $id"; else event="FAILED: $id ($status)"; fi
          echo "CODEX $event in $time \"$summary\" — /codex:result $id" ;;
      esac
    done <<< "$rows"
    mkdir -p "$state_dir" || fail "cannot restore state directory"
    printf '%s' "$seen" > "$state_dir/seen.tsv" || fail "cannot save job status"
    printf '%s' "$stalled" > "$state_dir/stalled" || fail "cannot save stalled jobs"
    first=0
  else
    fails=$((fails + 1))
    if [[ $fails == 5 ]]; then
      echo "CODEX WATCHER DEGRADED: $fails consecutive status failures"; degraded=1
    fi
  fi
  rm -f "$snapshot"
  sleep "$poll" &
  wait "$!"
done
