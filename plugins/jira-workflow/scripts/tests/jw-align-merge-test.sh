#!/usr/bin/env bash
# Tests for jw-align.sh merge: the union of chunk reports. The anchor property
# is that merge(check(A), check(B)) prints the same bytes as check(A and B).
# That property is why the same pile gives the same ranks however the skill
# chunks it.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=align-lib.sh
. "$SCRIPT_DIR/align-lib.sh"

TODAY=2026-11-04
new_root
T=$(mktemp -d)
trap 'rm -rf "$WORK" "$T"' EXIT

# chk INPUT [ARGS...]: check at the pinned date. Sets OUT, ERR, and RC.
chk() { local in="$1"; shift; align check --today "$TODAY" "$@" <<<"$in"; }
# check_to FILE INPUT [ARGS...]: check, and write the report to FILE.
check_to() { local f="$1" in="$2"; shift 2; chk "$in" "$@"; printf '%s\n' "$OUT" > "$f"; }
# mrg ARGS...: run merge. Sets OUT, ERR, and RC.
mrg() { align merge "$@" </dev/null; }

# The pile: nine mixed issues, and every ancestor they need.
PG=$(issue PROJ-2 Program 3 indeterminate null)
PJ=$(issue PROJ-3 Project 2 indeterminate PROJ-2)
EP=$(issue PROJ-4 Epic 1 indeterminate PROJ-3)
SI=$(issue PROJ-1 'Strategic Initiative' 4 indeterminate null)
EPD=$(issue PROJ-6 Epic 1 done PROJ-3)
EPO=$(issue PROJ-7 Epic 1 indeterminate null '{"description":"## Purpose\nP"}')
ANCESTORS=$(arr "$PG" "$PJ" "$EP" "$SI" "$EPD" "$EPO")
ISSUES=$(arr \
  "$(issue PROJ-10 Story 0 indeterminate PROJ-4)" \
  "$(issue PROJ-11 Story 0 new null)" \
  "$(issue PROJ-12 Support 0 new null)" \
  "$(issue PROJ-14 Story 0 indeterminate null "$(parent_ext OTHER-5 Project 2 new High)")" \
  "$(issue PROJ-18 Story 0 indeterminate PROJ-6)" \
  "$(issue PROJ-20 Program 3 indeterminate PROJ-1)" \
  "$(issue PROJ-25 Story 0 new PROJ-7)" \
  "$(issue PROJ-61 Story 0 new null '{"priority":{"name":"High"}}')" \
  "$(issue PROJ-65 Story 0 new PROJ-4 '{"duedate":"2026-11-06"}')")
WHOLE=$(pile "$ISSUES" "$ANCESTORS")

chk "$WHOLE"; WHOLE_OUT="$OUT"
printf '%s\n' "$WHOLE_OUT" > "$T/whole.json"
assert_eq "0" "$RC" "the nine-issue pile checks cleanly"

# chunk_reports PILE N: check each chunk, and set CHUNK_FILES to the report files.
chunk_reports() {
  local line i=0 f
  CHUNK_FILES=()
  while IFS= read -r line; do
    f="$T/chunk-$2-$i.json"
    check_to "$f" "$line"
    CHUNK_FILES+=("$f")
    i=$((i + 1))
  done < <(split_pile "$1" "$2")
}

# --- Equivalence -----------------------------------------------------------

mrg "$T/whole.json"
assert_eq "$WHOLE_OUT" "$OUT" "merging one report returns that report"

chunk_reports "$WHOLE" 2
mrg "${CHUNK_FILES[@]}"
assert_eq "$WHOLE_OUT" "$OUT" "two chunks merge to the whole"
mrg "${CHUNK_FILES[1]}" "${CHUNK_FILES[0]}"
assert_eq "$WHOLE_OUT" "$OUT" "chunk order does not matter"

chunk_reports "$WHOLE" 3
mrg "${CHUNK_FILES[@]}"
assert_eq "$WHOLE_OUT" "$OUT" "three chunks merge to the whole"

# Chunks that share issues: the union holds each issue once.
check_to "$T/head.json" "$(printf '%s' "$WHOLE" | jq -c '.issues |= .[0:6]')"
check_to "$T/tail.json" "$(printf '%s' "$WHOLE" | jq -c '.issues |= .[4:]')"
mrg "$T/head.json" "$T/tail.json"
assert_eq "$WHOLE_OUT" "$OUT" "an issue in two chunks counts once"
assert_jq "the overlap run counts nine issues, not eleven" "$OUT" '.summary.count_in == 9 and (.issues | length) == 9'

# --- Recompute -------------------------------------------------------------

# The noise warning reads the union. One chunk of only partial issues carries
# the warning, and the union does not.
PARTIALS=$(arr "$(issue PROJ-25 Story 0 new PROJ-7)" "$(issue PROJ-26 Story 0 new PROJ-7)" "$(issue PROJ-27 Story 0 new PROJ-7)")
OTHERS=$(printf '%s' "$ISSUES" | jq -c 'map(select(.key != "PROJ-25"))')
check_to "$T/partials.json" "$(pile "$PARTIALS" "$ANCESTORS")"
check_to "$T/others.json" "$(pile "$OTHERS" "$ANCESTORS")"
assert_jq "a chunk of only partial issues carries the warning" "$(cat "$T/partials.json")" '.warnings | length == 1'
mrg "$T/partials.json" "$T/others.json"
assert_eq "[]" "$(printf '%s' "$OUT" | jq -c .warnings)" "the merged report takes its warning from the union"
assert_eq "11" "$(printf '%s' "$OUT" | jq -r .summary.count_in)" "the summary is recomputed over the union"

# The warning names the chain tops of the union. Each chunk alone names its own
# count, and the merged report names the sum, as one check over the whole pile does.
MORE=$(arr "$(issue PROJ-28 Story 0 new PROJ-7)" "$(issue PROJ-29 Story 0 new PROJ-7)" "$(issue PROJ-30 Story 0 new null)")
check_to "$T/more.json" "$(pile "$MORE" "$ANCESTORS")"
assert_eq "Epic (3 issues)" "$(jq -r '.warnings[0]' "$T/partials.json" | sed -n 's/.*end at \(.*\)\. Set.*/\1/p')" \
  "one chunk names its own three issues"
mrg "$T/partials.json" "$T/more.json"
assert_eq "Epic (5 issues)" "$(printf '%s' "$OUT" | jq -r '.warnings[0]' | sed -n 's/.*end at \(.*\)\. Set.*/\1/p')" \
  "the merged warning counts the union"
MERGED="$OUT"
chk "$(pile "$(jq -nc --argjson a "$PARTIALS" --argjson b "$MORE" '$a + $b')" "$ANCESTORS")"
assert_eq "$OUT" "$MERGED" "the merged report with a warning equals the check of the whole"
chk "$(pile "$(jq -nc --argjson a "$PARTIALS" --argjson b "$OTHERS" '$a + $b')" "$ANCESTORS")"
assert_eq "$OUT" "$(mrg "$T/partials.json" "$T/others.json"; printf '%s' "$OUT")" "the union of those chunks equals the check of the whole"

# --- Failures --------------------------------------------------------------

chunk_reports "$WHOLE" 2
align check --today 2026-11-05 <<<"$(split_pile "$WHOLE" 2 | tail -n 1)"; printf '%s\n' "$OUT" > "$T/other-day.json"
mrg "${CHUNK_FILES[0]}" "$T/other-day.json"
assert_eq "2/yes" "$RC/$([[ "$ERR" == *today* ]] && echo yes || echo "$ERR")" "reports with different meta exit 2 and name the field"

FIRST_KEY=$(jq -r '.issues[0].key' "$T/whole.json")
jq -c '.issues[0].summary = "Changed after the first fetch"' "$T/whole.json" > "$T/changed.json"
mrg "$T/whole.json" "$T/changed.json"
assert_eq "3" "$RC" "a duplicate key with different data exits 3"
assert_jq "the conflict names the key" "$OUT" ".error == \"conflicting_issues\" and .keys == [\"$FIRST_KEY\"]"
assert_eq "yes" "$([[ "$ERR" == *conflicting_issues* && "$ERR" == *"$FIRST_KEY"* ]] && echo yes || echo "$ERR")" "stderr names the conflict and the key"
jq -c '.issues[0].order = 99' "$T/whole.json" > "$T/reordered.json"
mrg "$T/whole.json" "$T/reordered.json"
assert_eq "$WHOLE_OUT" "$OUT" "a change to order alone is not a conflict"

jq -c '.cards["PROJ-4"].missing = ["kpis"]' "$T/whole.json" > "$T/card-changed.json"
mrg "$T/whole.json" "$T/card-changed.json"
assert_eq "3" "$RC" "a card that differs exits 3"
assert_jq "the card conflict names the key" "$OUT" '.error == "conflicting_cards" and .keys == ["PROJ-4"]'

# expect counts: total 9, no_parent 3 (PROJ-11, PROJ-12, PROJ-61), priority:High 1.
mrg --expect total=9 --expect no_parent=3 --expect priority:High=1 "$T/whole.json"
assert_eq "0/$WHOLE_OUT" "$RC/$OUT" "right counts exit 0 and print the report"
mrg --expect total=8 "$T/whole.json"
assert_eq "3" "$RC" "a wrong total exits 3"
assert_jq "the total mismatch names the count" "$OUT" \
  '.error == "expect_mismatch" and .mismatches == [{"name":"total","expected":8,"actual":9}]'
mrg --expect no_parent=2 "$T/whole.json"
assert_jq "a wrong no_parent count exits 3 with expect_mismatch" "$OUT" \
  '.error == "expect_mismatch" and .mismatches == [{"name":"no_parent","expected":2,"actual":3}]'
mrg --expect priority:High=4 "$T/whole.json"
assert_jq "a wrong priority count exits 3 with expect_mismatch" "$OUT" \
  '.error == "expect_mismatch" and .mismatches == [{"name":"priority:High","expected":4,"actual":1}]'
mrg --expect total=8 --expect priority:High=1 --expect no_parent=2 "$T/whole.json"
assert_jq "two wrong counts list both, sorted by name" "$OUT" \
  '[.mismatches[].name] == ["no_parent","total"]'
assert_eq "yes" "$([[ "$ERR" == *total* && "$ERR" == *no_parent* ]] && echo yes || echo "$ERR")" "stderr names each wrong count"

VERY=$(pile "$(arr "$(issue PROJ-11 Story 0 new null '{"priority":{"name":"Very High"}}')")" '[]')
check_to "$T/very.json" "$VERY"
mrg --expect "priority:Very High=1" "$T/very.json"
assert_eq "0" "$RC" "a priority name with a space works"

# expect_rc2 DESC ARGS...: merge exits 2.
expect_rc2() { local desc="$1"; shift; mrg "$@"; assert_eq "2" "$RC" "$desc exits 2"; }
expect_rc2 "--expect with no count" --expect total "$T/whole.json"
expect_rc2 "--expect with a count that is not a number" --expect total=x "$T/whole.json"
expect_rc2 "--expect with an unknown name" --expect foo=1 "$T/whole.json"
expect_rc2 "--expect with an empty priority name" --expect priority:=1 "$T/whole.json"
expect_rc2 "a repeated --expect name" --expect total=9 --expect total=9 "$T/whole.json"
expect_rc2 "--expect without a value" "$T/whole.json" --expect
expect_rc2 "an unknown flag" --bogus "$T/whole.json"
expect_rc2 "no report files"
expect_rc2 "an unreadable file" /nonexistent/report.json
printf '%s' '{"not":"a report"}' > "$T/not-report.json"
expect_rc2 "a file that is not a report" "$T/not-report.json"
printf '%s' 'not json' > "$T/not-json.json"
expect_rc2 "a file that is not JSON" "$T/not-json.json"
printf '%s\n' "$(jq -nc '{error: "missing_ancestors", keys: ["PROJ-4"]}')" > "$T/error-report.json"
expect_rc2 "the output of a failed check" "$T/error-report.json"

align_finish
