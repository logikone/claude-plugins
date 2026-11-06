#!/usr/bin/env bash
# Tests for jw-review.sh digest: the compact text that the skill reads in place of the
# report. The anchor property is completeness. Every finding, orphan, catch-all, hint,
# and candidate in the report appears exactly once, and no text is cut. Nothing here
# fails on size, because a cap would drop data.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=review-lib.sh
. "$SCRIPT_DIR/review-lib.sh"

TODAY=2026-11-06
new_root
hier '{"anchor_type":"Program"}'
T=$(mktemp -d)
trap 'rm -rf "$WORK" "$T"' EXIT

# digest_of INPUT_JSON: run check, then digest. Sets DIGEST, REPORT, and DERR.
digest_of() {
  printf '%s\n' "$1" > "$T/in.json"
  review check --today "$TODAY" "$T/in.json"
  REPORT="$OUT"
  printf '%s\n' "$REPORT" > "$T/report.json"
  review digest "$T/report.json"
  DIGEST="$OUT"
  DERR="$ERR"
}

# section NAME: the lines of one section of the digest.
section() { printf '%s\n' "$DIGEST" | awk -v s="== $1" '$0 == s {on = 1; next} /^== / {on = 0} on'; }

# One quiet container with a parent, for the cases that need a container and no finding.
E1=$(rissue PROJ-4 Epic 1 new "$(par PROJ-799 Program 3 new)")

# A mixed site: several codes, orphans, a catch-all, and a hint.
LONG=$(printf 'L%.0s' $(seq 1 300))
M_READY=$(rissue PROJ-700 Epic 1 indeterminate "$(par PROJ-799 Program 3 new)" "$(jq -nc --arg s "$LONG" '{summary: $s, description: "## Purpose\nShip it.\n\nSecond paragraph.\n- one\n- two"}')")
M_EMPTY=$(rissue PROJ-701 Epic 1 indeterminate "$(par PROJ-799 Program 3 new)")
M_NOPAR=$(rissue PROJ-702 Epic 1 new '{"summary":"No\tparent here"}')
M_CA=$(rissue PROJ-703 Epic 1 new "$(par PROJ-799 Program 3 new)" '{"labels":["catch-all"],"description":"## Purpose\nP\n## Admission test\nA"}')
M_HINT=$(rissue PROJ-704 Epic 1 new "$(par PROJ-799 Program 3 new)" '{"summary":"Misc stuff"}')
M_NODESC=$(rissue PROJ-705 Epic 1 new "$(par PROJ-799 Program 3 new)" '{"description":null}')
M_CLOSED=$(rissue PROJ-710 Story 0 done "$(par PROJ-700 Epic 1 indeterminate)")
O1=$(rissue PROJ-720 Story 0 new '{"labels":["team-a"],"summary":"Alpha thing"}')
O2=$(rissue PROJ-721 Story 0 new '{"labels":["team-a"],"summary":"Beta thing"}')
O3=$(rissue PROJ-722 Story 0 new '{"labels":["team-a","x"],"summary":"Gamma thing"}')
O4=$(rissue PROJ-723 Story 0 new '{"summary":"Billing export fails"}')
O5=$(rissue PROJ-724 Story 0 new '{"summary":"Billing report is slow"}')
O6=$(rissue PROJ-725 Story 0 new '{"summary":"Lonely unrelated item"}')
MIX=$(chk_input "$(arr "$M_READY" "$M_EMPTY" "$M_NOPAR" "$M_CA" "$M_HINT" "$M_NODESC")" "$(arr "$O1" "$O2" "$O3" "$O4" "$O5" "$O6")" '[]' "$(arr "$M_CLOSED")")
digest_of "$MIX"
assert_eq "0" "$RC" "digest exits 0 for a mixed report"

# --- The shape ----------------------------------------------------------------------------

assert_eq "== act|== notice|== orphans|== no-parent|== catch-all-hints|== candidate-text|== containers" \
  "$(printf '%s\n' "$DIGEST" | grep '^== ' | tr '\n' '|' | sed 's/|$//')" "the seven sections come in the specified order"
assert_eq "#" "$(printf '%s\n' "$DIGEST" | head -n 1 | cut -c1-1)" "the first line is a comment that gives the date and the counts"
case "$(printf '%s\n' "$DIGEST" | head -n 1)" in
  "# today=2026-11-06 project=PROJ containers=6 children=6 recent_closed=0 probe=1 verified=none") HEAD_OK=yes ;;
  *) HEAD_OK="$(printf '%s\n' "$DIGEST" | head -n 1)" ;;
esac
assert_eq "yes" "$HEAD_OK" "the comment line names the counts and the verified queries"

# --- Completeness -------------------------------------------------------------------------------

# Every (code, key) pair of the report appears exactly once, in the act, notice, or no-parent section.
PAIRS=$(printf '%s' "$REPORT" | jq -r '.findings[] | "\(.code)\t\(.key)"' | sort)
SEEN=$( { section act; section notice; section no-parent; } | cut -f1,2 | sort)
assert_eq "$PAIRS" "$SEEN" "every finding of the report appears exactly once"
assert_jq "the report has findings of several codes" "$REPORT" '[.findings[].code] | unique | length >= 4'
assert_eq "no-parent" "$(section no-parent | cut -f1 | sort -u | tr '\n' ' ' | sed 's/ $//')" "the no-parent section holds the no-parent findings"
assert_eq "0" "$(section notice | cut -f1 | grep -c '^no-parent$' || true)" "no-parent is not repeated in the notice section"
assert_eq "$(printf '%s' "$REPORT" | jq -r '.findings[] | select(.level == "act") | .key' | sort)" \
  "$(section act | cut -f2 | sort)" "the act section holds the act findings"

assert_eq "$(printf '%s' "$REPORT" | jq -r '.orphans[].key' | sort)" "$(section orphans | cut -f2 | sort)" \
  "every orphan appears exactly once"
assert_eq "6" "$(section orphans | wc -l | tr -d ' ')" "six orphans give six lines"
assert_eq "$(printf '%s' "$REPORT" | jq -r '(.catch_alls[] | "catch-all\t\(.key)"), (.hints[] | "hint\t\(.key)")' | sort)" \
  "$(section catch-all-hints | cut -f1,2 | sort)" "every catch-all and every hint appears exactly once"
assert_eq "$(printf '%s' "$REPORT" | jq -r '.candidates[].key' | sort)" \
  "$(section candidate-text | grep '^-- ' | cut -c4- | sort)" "every candidate appears exactly once"

# The containers section lists every open container once, so the skill can pick a parent.
assert_eq "$(printf '%s' "$REPORT" | jq -r '.containers[].key' | sort)" "$(section containers | cut -f1 | sort)" \
  "every open container appears exactly once in the containers section"
assert_eq "PROJ-700	Epic	In Progress	0	PROJ-799	2026-11-06T00:00:00.000+0000	$LONG" "$(section containers | grep '^PROJ-700')" \
  "a container row holds key, type, status, the open child count, the parent, the last update, and the whole summary"
assert_eq "PROJ-702	Epic	To Do	0		2026-11-06T00:00:00.000+0000	No parent here" "$(section containers | grep '^PROJ-702')" \
  "a container with no parent has an empty parent field"

# A finding line holds the code, the key, the type, the status, and the full summary.
assert_eq "ready-to-close	PROJ-700	Epic	In Progress	$LONG" "$(section act | grep '^ready-to-close')" \
  "a finding line holds code, key, type, status, and the whole 300-character summary"

# A tab in a summary does not break the line.
assert_eq "no-parent	PROJ-702	Epic	To Do	No parent here" "$(section no-parent)" \
  "a tab in a summary becomes a space, so the line keeps its five fields"

# --- Candidate text ---------------------------------------------------------------------------------

EXPECTED_DESC=$'## Purpose\nShip it.\n\nSecond paragraph.\n- one\n- two'
GOT_DESC=$(section candidate-text | awk '/^-- PROJ-700$/ {on = 1; next} /^-- / {on = 0} on' | sed $'s/^\t//')
assert_eq "$EXPECTED_DESC" "$GOT_DESC" "a candidate's multi-line description arrives whole, one tab in front of each line"

# --- Grouping --------------------------------------------------------------------------------------------

group_of() { section orphans | awk -F'\t' -v k="$1" '$2 == k {print $1}'; }
assert_eq "label:team-a/label:team-a/label:team-a" "$(group_of PROJ-720)/$(group_of PROJ-721)/$(group_of PROJ-722)" \
  "three orphans with a shared label share a group"
assert_eq "word:billing/word:billing" "$(group_of PROJ-723)/$(group_of PROJ-724)" \
  "two orphans with a shared title word share a group"
assert_eq "ungrouped" "$(group_of PROJ-725)" "an orphan that shares nothing is ungrouped"

# A shared label wins over a shared word. Ties between words break by the alphabet.
G1=$(rissue PROJ-730 Story 0 new '{"labels":["team-b"],"summary":"Billing cleanup"}')
G2=$(rissue PROJ-731 Story 0 new '{"labels":["team-b"],"summary":"Other thing"}')
G3=$(rissue PROJ-732 Story 0 new '{"summary":"Billing zebra apple"}')
G4=$(rissue PROJ-733 Story 0 new '{"summary":"Zebra apple fruit"}')
digest_of "$(chk_input "$(arr "$E1")" "$(arr "$G1" "$G2" "$G3" "$G4")")"
assert_eq "label:team-b/label:team-b" "$(group_of PROJ-730)/$(group_of PROJ-731)" "a shared label wins over a shared word"
assert_eq "word:apple/word:apple" "$(group_of PROJ-732)/$(group_of PROJ-733)" \
  "when two words tie, the alphabet decides"

# --- Plain cases -----------------------------------------------------------------------------------------------

digest_of "$(chk_input "$(arr "$E1")" '[]')"
assert_eq "0" "$RC" "a quiet report gives a digest"
assert_eq "0/0/0/0/0/1" "$(section act | wc -l | tr -d ' ')/$(section notice | wc -l | tr -d ' ')/$(section orphans | wc -l | tr -d ' ')/$(section no-parent | wc -l | tr -d ' ')/$(section candidate-text | wc -l | tr -d ' ')/$(section containers | wc -l | tr -d ' ')" \
  "a quiet report gives six empty sections and a containers section with its one container"

digest_of "$MIX"
FIRST="$DIGEST"
review digest "$T/report.json"
assert_eq "$FIRST" "$OUT" "the same report gives the same bytes"

printf '%s\n' "$REPORT" | jq -c '.meta.expected = {containers: 6, children: 6, recent_closed: 0, probe: 1}' > "$T/verified.json"
review digest "$T/verified.json"
assert_eq "containers,children,recent_closed,probe" "$(printf '%s\n' "$OUT" | head -n 1 | sed 's/.*verified=//')" \
  "the comment line lists the queries that --expect verified"

NOTAPPLY=$(printf '%s\n' "$REPORT" | jq -c '{meta: {applies: false, today: .meta.today, project: null, input: .meta.input, expected: {}}}')
printf '%s\n' "$NOTAPPLY" > "$T/na.json"
review digest "$T/na.json"
assert_eq "0/# applies=false today=2026-11-06" "$RC/$OUT" "a report that does not apply gives one line and exit 0"

# --- Size goes to stderr, and nothing fails on it ---------------------------------------------------------------

review digest "$T/report.json"
case "$ERR" in
  "jw-review.sh: digest: "[0-9]*" bytes, "[0-9]*" lines") SIZE=yes ;;
  *) SIZE="$ERR" ;;
esac
assert_eq "yes" "$SIZE" "a size line goes to stderr"
echo "info: $ERR"

# --- Bad calls -----------------------------------------------------------------------------------------------------

printf '[1]' > "$T/arr.json"
review digest "$T/arr.json"
assert_eq "2/jw-review.sh: the report must be one JSON object" "$RC/$ERR" "a report that is not an object exits 2"
printf '{"meta":{"applies":true}}' > "$T/short.json"
review digest "$T/short.json"
assert_eq "2/jw-review.sh: the report has no findings key" "$RC/$ERR" "a report with no findings exits 2"
review digest "$T/absent.json"
assert_eq "2/jw-review.sh: cannot read $T/absent.json" "$RC/$ERR" "an unreadable report exits 2"
review digest
assert_eq "2" "$RC" "digest with no file exits 2"
review digest "$T/report.json" "$T/report.json"
assert_eq "2" "$RC" "digest with two files exits 2"

align_finish
