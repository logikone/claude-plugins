#!/usr/bin/env bash
# Unit tests for scripts/jw-cache.sh — the .jira-workflow.cache.json helper.
# The invariants that matter: get never writes, put never clobbers siblings,
# and a miss is exit 1 with empty stdout so callers fall back to live Jira.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JW_CACHE="$(cd "$SCRIPT_DIR/.." && pwd)/jw-cache.sh"

PASS=0
FAIL=0
RC=0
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

# Runs jw-cache.sh against the current throwaway root. Sets RC.
cache() {
  local out rc
  out=$(CLAUDE_PROJECT_DIR="$WORK" bash "$JW_CACHE" "$@" 2>/dev/null)
  rc=$?
  printf '%s' "$out"
  # Callers capture this via `RC=$?` after the command substitution.
  return $rc
}

# --- misses -----------------------------------------------------------------

new_root
out=$(cache transition get WEB Story Backlog "In Progress"); RC=$?
assert_eq "1" "$RC" "transition get exits 1 when the cache file does not exist"
assert_eq "" "$out" "a miss prints nothing so callers can test for empty"
# if/else, not A && B || C: ((PASS++)) evaluates to 0 the first time and would
# fall through to the C branch.
if [[ -f "$WORK/.jira-workflow.cache.json" ]]; then
  echo "FAIL: get created the cache file"; ((FAIL++)) || true
else
  echo "PASS: get does not create the cache file"; ((PASS++)) || true
fi

# A corrupt cache degrades to a miss rather than failing the caller
printf 'not json' > "$WORK/.jira-workflow.cache.json"
cache transition get WEB Story Backlog "In Progress" >/dev/null; RC=$?
assert_eq "1" "$RC" "a corrupt cache file reads as a miss"
rm -rf "$WORK"

# --- writes -----------------------------------------------------------------

new_root
cache transition put WEB Story Backlog "In Progress" 31 >/dev/null; RC=$?
assert_eq "0" "$RC" "transition put succeeds against a missing cache file"

out=$(cache transition get WEB Story Backlog "In Progress"); RC=$?
assert_eq "31" "$out" "transition get returns the id just written"

# The bug this whole script exists to prevent: a second write dropping the first
cache transition put API Bug "In Progress" Done 41 >/dev/null; RC=$?
out=$(cache transition get WEB Story Backlog "In Progress"); RC=$?
assert_eq "31" "$out" "a put for another project preserves the existing entry"
out=$(cache transition get API Bug "In Progress" Done); RC=$?
assert_eq "41" "$out" "the second project's entry is readable too"

# Nesting must be project → type → from → to, matching every skill's lookup
out=$(jq -r '.transitions.WEB.Story.Backlog["In Progress"]' "$WORK/.jira-workflow.cache.json")
assert_eq "31" "$out" "transitions nest as project/type/from/to"

# points_field and cloud_id share the file without disturbing transitions
cache points-field put WEB Story '{"field_id":"customfield_10016","field_name":"Story Points","type":"number"}' >/dev/null; RC=$?
cache cloud-id put abc123 >/dev/null; RC=$?
out=$(cache transition get WEB Story Backlog "In Progress"); RC=$?
assert_eq "31" "$out" "writing other cache sections preserves transitions"

out=$(cache points-field get WEB Story | jq -r '.field_id')
assert_eq "customfield_10016" "$out" "points-field get returns the stored field object"

out=$(cache cloud-id get); RC=$?
assert_eq "abc123" "$out" "cloud-id round-trips"

out=$(cache points-field get API Discovery); RC=$?
assert_eq "1" "$RC" "points-field get exits 1 for an uncached issue type"

out=$(jq -r '.fields.WEB.Story.points.field_id' "$WORK/.jira-workflow.cache.json")
assert_eq "customfield_10016" "$out" "the points-field alias writes into the role registry"

# Keys for sprint_field hold the project only. Jira scopes the sprint field
# to a board, not to an issue type. These cases pin that shape. A skill that
# adds a second level misses every correct write.
cache sprint-field put WEB '{"field_id":"customfield_10020","field_name":"Sprint"}' >/dev/null; RC=$?
assert_eq "0" "$RC" "sprint-field put accepts a project-keyed field object"

out=$(cache sprint-field get WEB | jq -r '.field_id')
assert_eq "customfield_10020" "$out" "sprint-field get returns the stored field object"

out=$(jq -r '.fields.WEB["*"].sprint.field_name' "$WORK/.jira-workflow.cache.json")
assert_eq "Sprint" "$out" "a project-scoped role is stored under the type key *"

out=$(cache sprint-field get API); RC=$?
assert_eq "1" "$RC" "sprint-field get exits 1 for an uncached project"

out=$(cache transition get WEB Story Backlog "In Progress"); RC=$?
assert_eq "31" "$out" "a sprint-field write preserves the transitions section"

out=$(cache sprint-field put WEB 'customfield_10020' 2>/dev/null); RC=$?
assert_eq "2" "$RC" "sprint-field put rejects a bare string instead of writing it"

out=$(cache sprint-field get WEB extra 2>/dev/null); RC=$?
assert_eq "2" "$RC" "sprint-field get rejects an issue-type argument it does not take"

# cached_at is refreshed on write so staleness is auditable
before=$(jq -r '.cached_at' "$WORK/.jira-workflow.cache.json")
sleep 1
cache transition put WEB Story "In Progress" Done 51 >/dev/null; RC=$?
after=$(jq -r '.cached_at' "$WORK/.jira-workflow.cache.json")
if [[ "$before" != "$after" ]]; then
  echo "PASS: put refreshes cached_at"; ((PASS++)) || true
else
  echo "FAIL: put refreshes cached_at (unchanged: $before)"; ((FAIL++)) || true
fi

# Written JSON stays valid and leaves no mktemp debris behind
if jq -e '.' "$WORK/.jira-workflow.cache.json" >/dev/null 2>&1; then
  echo "PASS: the written cache is valid JSON"; ((PASS++)) || true
else
  echo "FAIL: the written cache is valid JSON"; ((FAIL++)) || true
fi

leftovers=$(find "$WORK" -name '.jira-workflow.cache.json.*' | wc -l | tr -d ' ')
assert_eq "0" "$leftovers" "the atomic write leaves no temp files behind"

# --- usage errors -----------------------------------------------------------

cache points-field put WEB Discovery 'notjson' >/dev/null; RC=$?
assert_eq "2" "$RC" "points-field put rejects a non-JSON value"

cache transition get WEB Story >/dev/null; RC=$?
assert_eq "2" "$RC" "a wrong argument count is a usage error, not a miss"

cache bogus-section get >/dev/null; RC=$?
assert_eq "2" "$RC" "an unknown section is a usage error"

# --- the role registry ------------------------------------------------------

new_root
cache field put WEB Story epic_link '{"field_id":"customfield_10014"}' >/dev/null; RC=$?
assert_eq "0" "$RC" "field put accepts a known role"

out=$(cache field get WEB Story epic_link | jq -r '.field_id')
assert_eq "customfield_10014" "$out" "field get returns the role just written"

out=$(cache field get WEB Bug epic_link); RC=$?
assert_eq "1" "$RC" "a role written for one issue type does not leak to another"

# A project-wide entry backstops every type that has no entry of its own.
cache field put WEB '*' epic_link '{"field_id":"customfield_10008"}' >/dev/null
out=$(cache field get WEB Bug epic_link | jq -r '.field_id')
assert_eq "customfield_10008" "$out" "an unlisted type falls through to the * entry"
out=$(cache field get WEB Story epic_link | jq -r '.field_id')
assert_eq "customfield_10014" "$out" "an exact type entry beats the * entry"

# The negative cache. Without this a project with no epic-link field pays the
# *all discovery fetch on every run, because a miss is indistinguishable from
# never having looked.
cache field put WEB Discovery epic_link '{"field_id":null}' >/dev/null
out=$(cache field get WEB Discovery epic_link); RC=$?
assert_eq "0" "$RC" "a recorded absence is a hit, not a miss"
assert_eq '{"field_id":null}' "$out" "the absence marker survives the round trip"

out=$(cache field get WEB Story teamname 2>/dev/null); RC=$?
assert_eq "2" "$RC" "an unknown role is a usage error rather than a silent write"

out=$(cache field put WEB Story sprint '{"field_id":"customfield_10020"}' 2>/dev/null); RC=$?
assert_eq "2" "$RC" "a project-scoped role cannot be filed under a real issue type"

out=$(cache field put WEB Story epic_link 'notjson' 2>/dev/null); RC=$?
assert_eq "2" "$RC" "field put rejects a non-JSON value"
rm -rf "$WORK"

# --- reading a cache written before the role registry existed ---------------

new_root
cat > "$WORK/.jira-workflow.cache.json" <<'LEGACY'
{"story_points_field":{"WEB":{"Story":{"field_id":"customfield_10048","type":"number"}}},
 "sprint_field":{"WEB":{"field_id":"customfield_10020"}}}
LEGACY
out=$(cache points-field get WEB Story | jq -r '.field_id')
assert_eq "customfield_10048" "$out" "points-field reads a pre-registry cache unchanged"
out=$(cache sprint-field get WEB | jq -r '.field_id')
assert_eq "customfield_10020" "$out" "sprint-field reads a pre-registry cache unchanged"
out=$(cache field get WEB Story points | jq -r '.field_id')
assert_eq "customfield_10048" "$out" "the role name reaches the pre-registry entry too"

# forget has to clear both shapes. Dropping only the registry entry would let
# the legacy read-through serve the stale value straight back.
cache forget field WEB Story points >/dev/null
out=$(cache points-field get WEB Story); RC=$?
assert_eq "1" "$RC" "forget clears the pre-registry entry as well as the new one"
rm -rf "$WORK"

# A pre-registry cache has no `fields` section at all, so a role it never held
# misses. That miss is the self-heal signal, and the put that answers it has
# to build the section from nothing.
new_root
cat > "$WORK/.jira-workflow.cache.json" <<'LEGACY'
{"story_points_field":{"WEB":{"Story":{"field_id":"customfield_10048","type":"number"}}},
 "sprint_field":{"WEB":{"field_id":"customfield_10020"}}}
LEGACY
out=$(cache field get WEB Story epic_link); RC=$?
assert_eq "1" "$RC" "a role the pre-registry cache never held is a miss, not a recorded absence"
cache field put WEB Story epic_link '{"field_id":"parent"}' >/dev/null; RC=$?
assert_eq "0" "$RC" "field put creates the registry section in a pre-registry cache"
out=$(cache field get WEB Story epic_link | jq -r '.field_id')
assert_eq "parent" "$out" "the self-healed entry reads back"
out=$(cache points-field get WEB Story | jq -r '.field_id')
assert_eq "customfield_10048" "$out" "the pre-registry sections survive the write"
rm -rf "$WORK"

# --- sprints ----------------------------------------------------------------

new_root
# Verbatim shape returned by searchJiraIssuesUsingJql for the sprint field.
SPRINTS='[{"id":18102,"name":"Week 36","state":"closed","boardId":1811,"startDate":"2026-08-31T18:03:10.015Z","endDate":"2026-09-07T18:03:54.000Z","completeDate":"2026-09-08T16:09:53.153Z"},{"id":18155,"name":"Week 37","state":"active","boardId":1811,"startDate":"2026-09-08T16:14:53.293Z","endDate":"2099-09-15T16:14:47.000Z"},{"id":18156,"name":"Week 38","state":"future","boardId":1811}]'
cache sprints put DEMO "$SPRINTS" >/dev/null; RC=$?
assert_eq "0" "$RC" "sprints put accepts the array of sprint objects"

out=$(cache sprints get DEMO | jq -r '.known | length')
assert_eq "3" "$out" "sprints get returns every known sprint, not only the active one"
out=$(cache sprints get DEMO | jq -r '.refreshed_at | type')
assert_eq "string" "$out" "each project carries its own refreshed_at"

out=$(cache sprints active DEMO | jq -r '.id')
assert_eq "18155" "$out" "sprints active picks the entry whose state is active"

# `sprints active` prints an object, so a caller naturally hands one back.
# put takes it and stores a one-entry history rather than failing.
cache sprints put DEMO '{"id":91,"name":"Week 99","state":"active","endDate":"2099-01-01T00:00:00.000Z"}' >/dev/null; RC=$?
assert_eq "0" "$RC" "sprints put accepts a lone sprint object"
out=$(cache sprints get DEMO | jq -r '.known | length')
assert_eq "1" "$out" "a lone object is stored as a one-entry history"
out=$(cache sprints active DEMO | jq -r '.id')
assert_eq "91" "$out" "sprints active reads back the object form"
out=$(cache sprints put DEMO '"Week 99"' 2>/dev/null); RC=$?
assert_eq "2" "$RC" "sprints put rejects a shape that is neither array nor object"

# Restore the three-sprint fixture for the staleness tests below.
cache sprints put DEMO "$SPRINTS" >/dev/null

out=$(cache sprints active API); RC=$?
assert_eq "1" "$RC" "sprints active exits 1 for an uncached project"

# endDate is the PLANNED end and a sprint routinely stays open past it, so
# this is a freshness bound rather than a verdict: past it the caller asks
# Jira again and usually gets the same sprint back.
jq '.sprints.DEMO.known |= map(if .id == 18155 then .endDate = "2000-01-01T00:00:00.000Z" else . end)'   "$WORK/.jira-workflow.cache.json" > "$WORK/t" && mv "$WORK/t" "$WORK/.jira-workflow.cache.json"
out=$(cache sprints active DEMO); RC=$?
assert_eq "1" "$RC" "an active sprint past its endDate is not served from cache"
out=$(cache sprints get DEMO | jq -r '.known | length')
assert_eq "3" "$out" "a stale active sprint is still readable through sprints get"

# state is the only authoritative liveness signal, and only Jira has it.
jq '.sprints.DEMO.known |= map(.state = "closed")'   "$WORK/.jira-workflow.cache.json" > "$WORK/t" && mv "$WORK/t" "$WORK/.jira-workflow.cache.json"
out=$(cache sprints active DEMO); RC=$?
assert_eq "1" "$RC" "no active entry reads as a miss so the caller discovers"

# A future sprint has no dates yet. Treat it as unusable rather than current.
jq '.sprints.DEMO.known |= map(.state = "active" | del(.endDate))'   "$WORK/.jira-workflow.cache.json" > "$WORK/t" && mv "$WORK/t" "$WORK/.jira-workflow.cache.json"
out=$(cache sprints active DEMO); RC=$?
assert_eq "1" "$RC" "an active entry with no endDate is not trusted"

# Jira's Agile API writes dates with the board's UTC offset, for example
# 2026-05-08T17:00:00.000+10:00. The freshness bound compares instants, so an
# offset must shift the value and not just sort as text.
# end_in_zone SECONDS-FROM-NOW HOURS-FROM-UTC OFFSET: the instant now+SECONDS,
# written as the local time in a zone HOURS from UTC, with that offset.
end_in_zone() {
  jq -rn --argjson s "$1" --argjson h "$2" --arg z "$3" \
    '((now + $s + $h * 3600) | strftime("%Y-%m-%dT%H:%M:%S")) + ".000" + $z'
}
put_active_sprint() {
  cache sprints put DEMO "[{\"id\":7,\"name\":\"Week 7\",\"state\":\"active\",\"endDate\":\"$1\"}]" >/dev/null
}

put_active_sprint "$(end_in_zone -10800 14 +14:00)"
out=$(cache sprints active DEMO); RC=$?
assert_eq "1" "$RC" "an end 3h past, written 14h ahead of UTC, is not served from cache"

put_active_sprint "$(end_in_zone 10800 -10 -10:00)"
out=$(cache sprints active DEMO | jq -r '.id'); RC=$?
assert_eq "7" "$out" "an end 3h ahead, written 10h behind UTC, is served from cache"

put_active_sprint "2099-01-01T00:00:00Z"
out=$(cache sprints active DEMO | jq -r '.id'); RC=$?
assert_eq "7" "$out" "an endDate without milliseconds is read"

put_active_sprint "soon"
out=$(cache sprints active DEMO); RC=$?
assert_eq "1" "$RC" "an endDate that is not a timestamp is not trusted"

cache sprints put WEB '[]' >/dev/null
cache forget sprints DEMO >/dev/null; RC=$?
out=$(cache sprints get DEMO); RC=$?
assert_eq "1" "$RC" "forget sprints drops the project"
out=$(cache sprints get WEB | jq -r '.known | length')
assert_eq "0" "$out" "forget sprints leaves another project intact"
rm -rf "$WORK"

# --- forget -----------------------------------------------------------------

new_root
cache transition put WEB Story Backlog "In Progress" 31 >/dev/null
cache transition put WEB Bug Backlog "In Progress" 32 >/dev/null
cache transition put API Story Backlog "In Progress" 33 >/dev/null

cache forget transition WEB Story >/dev/null
out=$(cache transition get WEB Story Backlog "In Progress"); RC=$?
assert_eq "1" "$RC" "forget transition with a type drops that type"
out=$(cache transition get WEB Bug Backlog "In Progress"); RC=$?
assert_eq "32" "$out" "forget transition with a type leaves sibling types alone"

cache forget transition WEB >/dev/null
out=$(cache transition get WEB Bug Backlog "In Progress"); RC=$?
assert_eq "1" "$RC" "forget transition without a type drops the whole project"
out=$(cache transition get API Story Backlog "In Progress"); RC=$?
assert_eq "33" "$out" "forget transition leaves another project intact"

cache forget bogus WEB >/dev/null; RC=$?
assert_eq "2" "$RC" "forget rejects an unknown section"
rm -rf "$WORK"

# --- issue --------------------------------------------------------------

new_root
out=$(cache issue get DEMO-997); RC=$?
assert_eq "1" "$RC" "issue get misses on an unknown key"

cache issue put DEMO-1007 '{"parent":"DEMO-997","status":"In Progress","children":{}}' >/dev/null
out=$(cache issue get DEMO-1007 | jq -r '.status')
assert_eq "In Progress" "$out" "issue put records the initial snapshot"

cache issue set-status DEMO-1007 Done >/dev/null
out=$(cache issue get DEMO-1007 | jq -r '.status')
assert_eq "Done" "$out" "set-status patches status without touching parent"
out=$(cache issue get DEMO-1007 | jq -r '.parent')
assert_eq "DEMO-997" "$out" "set-status leaves parent intact"

cache issue set-parent DEMO-997 null >/dev/null
out=$(cache issue get DEMO-997 | jq -r '.parent')
assert_eq "null" "$out" "set-parent null records a root issue, not a miss"
out=$(cache issue get DEMO-997); RC=$?
assert_eq "0" "$RC" "a recorded null parent is still a hit"

cache issue set-child-status DEMO-997 DEMO-1007 Done >/dev/null
cache issue set-child-status DEMO-997 DEMO-1588 Open >/dev/null
out=$(cache issue get DEMO-997 | jq -r '.children["DEMO-1007"]')
assert_eq "Done" "$out" "set-child-status records one child"
out=$(cache issue get DEMO-997 | jq -r '.children["DEMO-1588"]')
assert_eq "Open" "$out" "set-child-status leaves a sibling child alone"

cache forget issue DEMO-1007 >/dev/null
out=$(cache issue get DEMO-1007); RC=$?
assert_eq "1" "$RC" "forget issue drops that key"
out=$(cache issue get DEMO-997); RC=$?
assert_eq "0" "$RC" "forget issue leaves another key intact"
rm -rf "$WORK"

# --- field ids: the union a listing skill requests before its first query ----
# A JQL search returns a fixed default field set, so a list skill names every
# cached custom field id in `fields` up front. The ids can sit under any issue
# type and any role, and under the pre-registry sections.

new_root
out=$(cache field ids WEB); RC=$?
assert_eq "1/" "$RC/$out" "field ids is a miss when the project has no cached field"

cache field put WEB Story points '{"field_id":"customfield_10016","type":"number"}' >/dev/null
cache field put WEB Bug points '{"field_id":"customfield_10016","type":"number"}' >/dev/null
cache field put WEB Story epic_link '{"field_id":"parent"}' >/dev/null
cache field put WEB '*' sprint '{"field_id":"customfield_10020"}' >/dev/null
cache field put WEB Discovery epic_link '{"field_id":null}' >/dev/null
cache field put API Story points '{"field_id":"customfield_20001","type":"number"}' >/dev/null
out=$(cache field ids WEB | tr '\n' ' '); RC=$?
assert_eq "customfield_10016 customfield_10020 parent" "$out" "field ids lists each id once, sorted, across types and roles, and skips a role recorded as absent"
out=$(cache field ids API | tr '\n' ' ')
assert_eq "customfield_20001" "$out" "field ids stays inside one project"
rm -rf "$WORK"

new_root
cat > "$WORK/.jira-workflow.cache.json" <<'JSON'
{"story_points_field":{"WEB":{"Story":{"field_id":"customfield_10048","type":"number"}}},
 "sprint_field":{"WEB":{"field_id":"customfield_10020"}}}
JSON
out=$(cache field ids WEB | tr '\n' ' ')
assert_eq "customfield_10020 customfield_10048" "$out" "field ids also reads the pre-registry sections"
rm -rf "$WORK"

# --- a cache file that is not a usable object -------------------------------
# The cache is a performance layer. A blank, truncated, or wrong-shaped file
# reads as a miss, and the next put replaces it. Before the fix a blank file
# made every put a silent no-op, so the cache never warmed again.

for bad in '' '   ' '[]' '"x"' 'null' '{not json' '{"a":1}{"b":2}'; do
  new_root
  printf '%s' "$bad" > "$WORK/.jira-workflow.cache.json"
  out=$(cache cloud-id get); RC=$?
  assert_eq "1/" "$RC/$out" "a cache holding '$bad' reads as a miss"
  cache cloud-id put abc >/dev/null; RC=$?
  out=$(cache cloud-id get)
  assert_eq "0/abc" "$RC/$out" "put replaces a cache holding '$bad'"
  rm -rf "$WORK"
done

# --- concurrent writers -----------------------------------------------------
# Worktree sessions share the main checkout's cache, so two writers can overlap.
# Each put is a read-modify-write. Without a lock the later mv drops the
# earlier writer's key.

new_root
for i in $(seq 1 16); do
  (
    CLAUDE_PROJECT_DIR="$WORK" JW_LOCK_TRACE="$WORK/lock-trace" \
      bash "$JW_CACHE" issue set-status "WEB-$i" Done >/dev/null 2>"$WORK/err-$i"
    echo $? >"$WORK/rc-$i"
  ) &
done
wait
out=$(jq '.issues | length' "$WORK/.jira-workflow.cache.json")
if [[ "$out" != "16" ]]; then
  # A lost key has two possible causes: a writer overlapped another, or a writer failed.
  # Print the evidence so a CI log tells them apart.
  echo "DIAG: keys present: $(jq -c '.issues | keys' "$WORK/.jira-workflow.cache.json")"
  for i in $(seq 1 16); do
    rc=$(cat "$WORK/rc-$i" 2>/dev/null || echo missing)
    if [[ "$rc" != "0" || -s "$WORK/err-$i" ]]; then
      echo "DIAG: writer $i exit $rc stderr: $(head -c 300 "$WORK/err-$i" 2>/dev/null)"
    fi
  done
  # The trace lists the lock events in append order. An acquire while another
  # pid holds the lock is an overlap. A reclaim, a takeover, a skipped release,
  # or a read-fallback names the path that let it happen.
  echo "DIAG: lock trace:"
  sed 's/^/DIAG:   /' "$WORK/lock-trace" 2>/dev/null
  awk '$3 == "acquire" { for (p in held) print "DIAG: overlap: " $2 " acquired while " p " held the lock"; held[$2] = 1 }
       $3 == "release" || $3 == "release-skip" { delete held[$2] }' "$WORK/lock-trace" 2>/dev/null
fi
assert_eq "16" "$out" "16 parallel writers each keep their key"
[[ ! -e "$WORK/.jira-workflow.cache.json.lock" ]]; RC=$?
assert_eq "0" "$RC" "the lock is released once the writers finish"
rm -rf "$WORK"

# A writer waits for a live holder, then writes once the holder lets go.
new_root
sleep 30 &
holder=$!
mkdir "$WORK/.jira-workflow.cache.json.lock"
printf '%s' "$holder" > "$WORK/.jira-workflow.cache.json.lock/pid"
cache cloud-id put blocked >/dev/null &
writer=$!
sleep 0.5
before=$(cache cloud-id get)
rm -rf "$WORK/.jira-workflow.cache.json.lock"
wait "$writer"
after=$(cache cloud-id get)
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
assert_eq "/blocked" "$before/$after" "a put waits while a live process holds the lock"
rm -rf "$WORK"

# A holder that died leaves its lock behind. The next writer must reclaim it
# instead of waiting on it forever.
new_root
sleep 0 &
dead=$!
wait "$dead"
mkdir "$WORK/.jira-workflow.cache.json.lock"
printf '%s' "$dead" > "$WORK/.jira-workflow.cache.json.lock/pid"
cache cloud-id put reclaimed >/dev/null; RC=$?
out=$(cache cloud-id get)
assert_eq "0/reclaimed" "$RC/$out" "a put reclaims a lock whose holder died"
rm -rf "$WORK"

# A holder that died between mkdir and the pid write leaves a lock with no pid.
new_root
mkdir "$WORK/.jira-workflow.cache.json.lock"
touch -t 200001010000 "$WORK/.jira-workflow.cache.json.lock"
cache cloud-id put reclaimed >/dev/null; RC=$?
out=$(cache cloud-id get)
assert_eq "0/reclaimed" "$RC/$out" "a put reclaims an old lock that has no pid"
rm -rf "$WORK"

# The age of a lock decides a takeover, never the time that a waiter has waited.
# A lock that holders keep refreshing stays young, so a waiter keeps waiting.
new_root
LOCKDIR="$WORK/.jira-workflow.cache.json.lock"
mkdir "$LOCKDIR"; printf '%s' "$$" > "$LOCKDIR/pid"
(
  end=$((SECONDS + 6))
  while [ "$SECONDS" -lt "$end" ]; do
    touch "$LOCKDIR"
    sleep 0.3
  done
  rm -rf "$LOCKDIR"
) &
CHURN=$!
JW_LOCK_STALE_SECONDS=2 cache cloud-id put early >/dev/null 2>&1 &
WAITER=$!
sleep 4
out=$(cache cloud-id get 2>/dev/null || true)
assert_eq "" "$out" "a waiter does not take a lock that is younger than the stale age"
wait "$CHURN" "$WAITER"
out=$(cache cloud-id get)
assert_eq "early" "$out" "the waiter writes once the lock is released"
rm -rf "$WORK"

# A live holder that never refreshes its lock is hung. A waiter takes the lock
# once its age passes the stale age, and does not wait out a fixed try count.
new_root
mkdir "$WORK/.jira-workflow.cache.json.lock"
sleep 300 & HUNG=$!
printf '%s' "$HUNG" > "$WORK/.jira-workflow.cache.json.lock/pid"
START=$SECONDS
JW_LOCK_STALE_SECONDS=2 cache cloud-id put taken >/dev/null; RC=$?
ELAPSED=$((SECONDS - START))
out=$(cache cloud-id get)
kill "$HUNG" 2>/dev/null; wait "$HUNG" 2>/dev/null
assert_eq "0/taken" "$RC/$out" "a put takes over a lock that a live holder left past the stale age"
[ "$ELAPSED" -lt 10 ]; assert_eq "0" "$?" "the takeover follows the stale age (took ${ELAPSED}s)"
rm -rf "$WORK"

# A writer whose lock was taken over must leave the new lock in place. A jq shim
# hands the lock to another live process while the writer computes its update.
new_root
LOCKDIR="$WORK/.jira-workflow.cache.json.lock"
sleep 300 & OTHER=$!
mkdir "$WORK/bin"
cat > "$WORK/bin/jq" <<EOF
#!/usr/bin/env bash
case "\$*" in
  *cached_at*) [ -d "$LOCKDIR" ] && printf '%s' "$OTHER" > "$LOCKDIR/pid" ;;
esac
exec "$(command -v jq)" "\$@"
EOF
chmod +x "$WORK/bin/jq"
PATH="$WORK/bin:$PATH" JW_LOCK_TRACE="$WORK/trace" cache cloud-id put late >/dev/null; RC=$?
out=$(cat "$LOCKDIR/pid" 2>/dev/null || echo gone)
assert_eq "0/$OTHER" "$RC/$out" "a writer does not remove a lock that another process took over"
grep -q " release-skip $OTHER\$" "$WORK/trace"
assert_eq "0" "$?" "the trace records a release that left the lock of another holder"
kill "$OTHER" 2>/dev/null; wait "$OTHER" 2>/dev/null
rm -rf "$WORK"

# The uutils mkdir of Ubuntu 26.04 can exit 0 for both of two racing calls. A
# mkdir shim that always exits 0 for an existing directory stands in for it. A
# put must still wait while a live process holds the lock.
new_root
LOCKDIR="$WORK/.jira-workflow.cache.json.lock"
sleep 30 & holder=$!
mkdir "$LOCKDIR"; printf '%s' "$holder" > "$LOCKDIR/pid"
mkdir "$WORK/bin"
cat > "$WORK/bin/mkdir" <<'EOF'
#!/usr/bin/env bash
[ -d "${!#}" ] && exit 0
exec /bin/mkdir "$@"
EOF
chmod +x "$WORK/bin/mkdir"
PATH="$WORK/bin:$PATH" cache cloud-id put racer >/dev/null &
writer=$!
sleep 0.5
before=$(cache cloud-id get)
rm -rf "$LOCKDIR"
wait "$writer"
after=$(cache cloud-id get)
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
assert_eq "/racer" "$before/$after" "a put waits for a live holder even when mkdir reports success"
rm -rf "$WORK"

# JW_LOCK_TRACE names a file. Each lock event appends one line: time, pid, event.
new_root
JW_LOCK_TRACE="$WORK/trace" cache cloud-id put traced >/dev/null
out=$(awk '{print $3}' "$WORK/trace" | paste -sd, -)
assert_eq "acquire,write,release" "$out" "a traced put logs an acquire, a write, and a release"
out=$(awk '{print $2}' "$WORK/trace" | sort -u | wc -l | tr -d ' ')
assert_eq "1" "$out" "the acquire and the release carry the same pid"
rm -rf "$WORK"

new_root
cache cloud-id put untraced >/dev/null
[ ! -e "$WORK/trace" ]; assert_eq "0" "$?" "a put without JW_LOCK_TRACE writes no trace"
rm -rf "$WORK"

new_root
sleep 0 & dead=$!; wait "$dead"
mkdir "$WORK/.jira-workflow.cache.json.lock"
printf '%s' "$dead" > "$WORK/.jira-workflow.cache.json.lock/pid"
JW_LOCK_TRACE="$WORK/trace" cache cloud-id put reclaimed >/dev/null
grep -q " reclaim-dead $dead\$" "$WORK/trace"
assert_eq "0" "$?" "the trace records the reclaim of a lock whose holder died"
rm -rf "$WORK"

# A cache file that exists but does not parse reads as empty. The trace records
# it, because a false empty read inside the lock also drops keys.
new_root
printf 'not json' > "$WORK/.jira-workflow.cache.json"
JW_LOCK_TRACE="$WORK/trace" cache cloud-id put fresh >/dev/null
grep -q " read-fallback " "$WORK/trace"
assert_eq "0" "$?" "the trace records a cache file that read as empty"
rm -rf "$WORK"

# --- issue-types ------------------------------------------------------------

TYPES='[{"id":"10075","name":"Story","subtask":false,"hierarchyLevel":0},{"id":"10000","name":"Epic","subtask":false,"hierarchyLevel":1},{"id":"10076","name":"Sub-task","subtask":true,"hierarchyLevel":-1}]'

new_root
out=$(cache issue-types get DEMO); RC=$?
assert_eq "1/" "$RC/$out" "issue-types get exits 1 with empty stdout when the cache file does not exist"
cache issue-types put DEMO "$TYPES" >/dev/null; RC=$?
assert_eq "0" "$RC" "issue-types put accepts an array of type objects"
out=$(cache issue-types get DEMO); RC=$?
assert_eq "0/Story,Epic,Sub-task" "$RC/$(printf '%s' "$out" | paste -sd, -)" \
  "issue-types get prints one name per line, in the order given"
out=$(cache issue-types get DEMO --json | jq -c 'map([.id, .hierarchyLevel])')
assert_eq '[["10075",0],["10000",1],["10076",-1]]' "$out" "issue-types get --json keeps id and hierarchyLevel"
out=$(jq -r '.project_types.DEMO | [(.types | length), (.fetched_at | type)] | join(",")' "$WORK/.jira-workflow.cache.json")
assert_eq "3,string" "$out" "the cache holds types and fetched_at under project_types"
rm -rf "$WORK"

new_root
cache issue-types put DEMO "$TYPES" >/dev/null
cache issue-types put DEMO '[{"id":"1","name":"Bug","subtask":false,"hierarchyLevel":0}]' >/dev/null
out=$(cache issue-types get DEMO)
assert_eq "Bug" "$out" "a second issue-types put replaces the list and does not merge"
rm -rf "$WORK"

new_root
cache issue-types put DEMO "$TYPES" >/dev/null
cache issue-types put API '[{"id":"2","name":"Discovery","subtask":false,"hierarchyLevel":0}]' >/dev/null
assert_eq "Discovery" "$(cache issue-types get API)" "two projects keep separate type lists"
assert_eq "Story,Epic,Sub-task" "$(cache issue-types get DEMO | paste -sd, -)" "a put for one project leaves another untouched"
out=$(cache issue-types get WEB); RC=$?
assert_eq "1/" "$RC/$out" "issue-types get exits 1 for a project that was never written"
rm -rf "$WORK"

new_root
for bad in '{"name":"Story"}' '"Story"' '[]' '[{"id":"1"}]' '[{"name":""}]' '[{"name":7}]' '["Story"]' 'not json'; do
  cache issue-types put DEMO "$bad" >/dev/null; RC=$?
  assert_eq "2" "$RC" "issue-types put rejects $bad"
done
cache issue-types put DEMO >/dev/null; RC=$?
assert_eq "2" "$RC" "issue-types put with no list exits 2"
if [[ -f "$WORK/.jira-workflow.cache.json" ]]; then
  echo "FAIL: a rejected put created the cache file"; ((FAIL++)) || true
else
  echo "PASS: a rejected put writes nothing"; ((PASS++)) || true
fi
rm -rf "$WORK"

new_root
cache issue-types put DEMO "$TYPES" >/dev/null
cache issue-types put API '[{"id":"2","name":"Discovery","subtask":false,"hierarchyLevel":0}]' >/dev/null
cache forget issue-types DEMO >/dev/null; RC=$?
assert_eq "0" "$RC" "forget issue-types exits 0"
out=$(cache issue-types get DEMO); RC=$?
assert_eq "1/" "$RC/$out" "forget issue-types makes get exit 1 for that project"
assert_eq "Discovery" "$(cache issue-types get API)" "forget issue-types leaves other projects alone"
rm -rf "$WORK"

new_root
cache issue-types put DEMO "$TYPES"
cache cloud-id put c1
cache issue-types get DEMO --site c1 >/dev/null; RC=$?
assert_eq "1" "$RC" "a host never trusts a legacy type list with an unknown site"
cache issue-types put DEMO '[{"name":"Story"}]' --site c1
cache issue-types put DEMO '[{"name":"Support"}]' --site c2
assert_eq "Story" "$(cache issue-types get DEMO)" "the default CLI reads the site's list"
cache cloud-id put c2
assert_eq "Support" "$(cache issue-types get DEMO)" "changing the default selects the other site's types"
cache issue-types put DEMO '[{"name":"Discovery"}]'
assert_eq "Discovery" "$(cache issue-types get DEMO --site c2)" "an unqualified put updates the default site"
cache forget issue-types DEMO --site c1
cache issue-types get DEMO --site c1 >/dev/null; RC=$?
assert_eq "1" "$RC" "forgetting a site's types drops its entry"
assert_eq "Discovery" "$(cache issue-types get DEMO)" "forgetting one site's types preserves the other site's list"
rm -rf "$WORK"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
