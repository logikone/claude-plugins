#!/usr/bin/env bash
# Tests for jw-align.sh prepare: the step that turns saved Jira responses into
# the input of check. The anchor property is that prepare over the raw
# responses prints what check reads from a hand-written projection, so the
# model never copies a large answer by hand. A wrapped search response gets
# its omitted keys filled, because Jira leaves a null or empty field out. A
# bare array stays strict, so a forgotten key still fails in check.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=align-lib.sh
. "$SCRIPT_DIR/align-lib.sh"

TODAY=2026-11-04
new_root
T=$(mktemp -d)
trap 'rm -rf "$WORK" "$T"' EXIT

# prep ARGS...: run prepare. Sets OUT, ERR, and RC.
prep() { align prepare "$@" </dev/null; }
# chk_file FILE: check a prepared input at the pinned date. Sets OUT, ERR, RC.
chk_file() { align check --today "$TODAY" "$1" </dev/null; }

# raw ISSUE_JSON: the issue as Jira returns it. Jira Cloud leaves out a parent
# that is null, so the parent key goes away.
raw() { printf '%s' "$1" | jq -c 'if .fields.parent == null then del(.fields.parent) else . end'; }
# wrap ISSUES_JSON: a whole search response, as searchJiraIssuesUsingJql returns it.
wrap() { jq -nc --argjson n "$1" '{issues: {nodes: $n, pageInfo: {hasNextPage: false}}}'; }
# save NAME JSON: write JSON to a file in the temp directory and print the path.
save() { printf '%s\n' "$2" > "$T/$1"; printf '%s' "$T/$1"; }

TYPES_F=$(save types.json "$(jq -nc --argjson t "$(types_json)" '{issueTypes: $t}')")

PG=$(issue PROJ-2 Program 3 indeterminate null)
EP=$(issue PROJ-4 Epic 1 indeterminate PROJ-2 '{"description":"## Purpose\nP"}')
S1=$(issue PROJ-10 Story 0 indeterminate PROJ-4)
S2=$(issue PROJ-11 Story 0 new null)
S3=$(issue PROJ-14 Story 0 indeterminate null "$(parent_ext OTHER-5 Project 2 new High)")
ISSUES=$(arr "$S1" "$S2" "$S3")
ANCESTORS=$(arr "$PG" "$EP")

PILE_F=$(save pile.json "$(wrap "$(arr "$(raw "$S1")" "$(raw "$S2")" "$(raw "$S3")")")")
ANC_F=$(save anc.json "$(wrap "$(arr "$(raw "$PG")" "$(raw "$EP")")")")

# --- The anchor property -------------------------------------------------------

prep --types "$TYPES_F" --pile "$PILE_F" --ancestors "$ANC_F"
assert_eq "0" "$RC" "prepare over raw responses exits 0"
BASE_OUT="$OUT"
printf '%s\n' "$BASE_OUT" > "$T/prepared.json"
chk_file "$T/prepared.json"
RAW_REPORT="$OUT"
assert_eq "0" "$RC" "check accepts the prepared input"
align check --today "$TODAY" <<<"$(pile "$ISSUES" "$ANCESTORS")"
assert_jq "the hand-written projection gives a report of three issues" "$OUT" '.issues | length == 3'
assert_eq "$OUT" "$RAW_REPORT" "prepare then check prints what check prints for the hand-written projection"

# --- Fills on a wrapped response -----------------------------------------------

assert_jq "an omitted parent becomes null" "$BASE_OUT" \
  '.issues[] | select(.key == "PROJ-11") | (.fields | has("parent")) and .fields.parent == null'
assert_jq "a field that is present keeps its value" "$BASE_OUT" \
  '.issues[] | select(.key == "PROJ-10") | .fields.priority.name == "Medium" and .fields.parent.key == "PROJ-4"'
assert_jq "a parent in another project keeps its nested object" "$BASE_OUT" \
  '.issues[] | select(.key == "PROJ-14") | .fields.parent.key == "OTHER-5" and .fields.parent.fields.issuetype.hierarchyLevel == 2'

SPARSE=$(issue PROJ-30 Story 0 new null | jq -c 'del(.fields.labels, .fields.issuelinks, .fields.duedate, .fields.priority, .fields.description)')
SPARSE_F=$(save sparse.json "$(wrap "$(arr "$(raw "$SPARSE")")")")
prep --types "$TYPES_F" --pile "$SPARSE_F"
assert_jq "an omitted labels becomes an empty array" "$OUT" '.issues[0].fields.labels == []'
assert_jq "an omitted issuelinks becomes an empty array" "$OUT" '.issues[0].fields.issuelinks == []'
assert_jq "an omitted duedate becomes null" "$OUT" '.issues[0].fields | has("duedate") and .duedate == null'
assert_jq "an omitted priority becomes null" "$OUT" '.issues[0].fields | has("priority") and .priority == null'
assert_jq "a pile issue gains no description" "$OUT" '.issues[0].fields | has("description") | not'

NODES_F=$(save nodes.json "$(jq -nc --argjson n "$(arr "$(raw "$S2")")" '{nodes: $n}')")
prep --types "$TYPES_F" --pile "$NODES_F"
assert_jq "a nodes object is filled like a search response" "$OUT" '.issues[0].fields | has("parent") and .parent == null'

ANC_SPARSE=$(issue PROJ-2 Program 3 indeterminate null | jq -c 'del(.fields.parent, .fields.duedate, .fields.priority, .fields.description)')
ANC_SPARSE_F=$(save anc-sparse.json "$(wrap "$(arr "$ANC_SPARSE")")")
prep --types "$TYPES_F" --pile "$PILE_F" --ancestors "$ANC_SPARSE_F"
assert_jq "an omitted description in an ancestor becomes null" "$OUT" \
  '.ancestors[0].fields | has("description") and .description == null'
assert_jq "an omitted parent in an ancestor becomes null" "$OUT" \
  '.ancestors[0].fields | has("parent") and .parent == null'

# --- A bare array stays strict -------------------------------------------------

STRICT_F=$(save strict.json "$(arr "$(raw "$S2")")")
prep --types "$TYPES_F" --pile "$STRICT_F"
assert_eq "0" "$RC" "prepare passes a bare array through"
assert_jq "a bare array is not filled" "$OUT" '.issues[0].fields | has("parent") | not'
printf '%s\n' "$OUT" > "$T/strict-prepared.json"
chk_file "$T/strict-prepared.json"
assert_eq "2" "$RC" "check still stops on a missing parent in a bare array"
assert_eq "jw-align.sh: PROJ-11: missing required key parent" "$ERR" "check names the missing key"

# --- Pages, duplicates, and an entry that cannot be filled ---------------------

P1=$(save p1.json "$(wrap "$(arr "$(raw "$S1")" "$(raw "$S2")")")")
CHANGED=$(issue PROJ-11 Story 0 new null '{"summary":"Changed while the pages loaded"}')
P2=$(save p2.json "$(wrap "$(arr "$(raw "$CHANGED")" "$(raw "$S3")")")")
prep --types "$TYPES_F" --pile "$P1" --pile "$P2" --ancestors "$ANC_F"
assert_jq "two pages join into one pile" "$OUT" '[.issues[].key] == ["PROJ-10", "PROJ-11", "PROJ-14"]'
assert_jq "a key on two pages counts once and the first page wins" "$OUT" \
  '[.issues[] | select(.key == "PROJ-11")] | length == 1 and .[0].fields.summary == "Summary of PROJ-11"'
printf '%s\n' "$OUT" > "$T/two-pages.json"
chk_file "$T/two-pages.json"
assert_eq "0" "$RC" "check accepts a pile joined from two pages"

A2=$(save a2.json "$(wrap "$(arr "$(raw "$EP")")")")
prep --types "$TYPES_F" --pile "$PILE_F" --ancestors "$ANC_F" --ancestors "$A2"
assert_jq "an ancestor on two pages counts once" "$OUT" '[.ancestors[].key] == ["PROJ-2", "PROJ-4"]'

STRANGE_F=$(save strange.json "$(jq -nc --argjson n "$(arr '"not an issue"' '{"key":"PROJ-40"}')" '{issues: {nodes: $n}}')")
prep --types "$TYPES_F" --pile "$STRANGE_F"
assert_eq "0" "$RC" "prepare leaves an entry it cannot fill for check to judge"
printf '%s\n' "$OUT" > "$T/strange-prepared.json"
chk_file "$T/strange-prepared.json"
assert_eq "2" "$RC" "check rejects the entry that prepare left alone"

# --- The rest of the output ----------------------------------------------------

prep --types "$TYPES_F" --pile "$PILE_F"
assert_jq "no ancestors file gives an empty ancestors list" "$OUT" '.ancestors == []'
assert_jq "types pass through as given" "$OUT" '.types.issueTypes | length == 10 and .[0].name == "Strategic Initiative"'
assert_eq "$(printf '%s' "$OUT" | jq -S -c .)" "$OUT" "prepare prints one sorted compact line"
FIRST="$OUT"
prep --types "$TYPES_F" --pile "$PILE_F"
assert_eq "$FIRST" "$OUT" "the same files give the same bytes"

# --- Bad calls -----------------------------------------------------------------

prep --types "$TYPES_F"
assert_eq "2" "$RC" "prepare with no pile exits 2"
assert_eq "jw-align.sh: prepare needs --pile FILE" "$ERR" "the no-pile message names the flag"

prep --pile "$PILE_F"
assert_eq "2" "$RC" "prepare with no types exits 2"
assert_eq "jw-align.sh: prepare needs --types FILE" "$ERR" "the no-types message names the flag"

prep --types "$TYPES_F" --types "$TYPES_F" --pile "$PILE_F"
assert_eq "2" "$RC" "two types files exit 2"
assert_eq "jw-align.sh: --types is given twice" "$ERR" "the twice message names the flag"

prep --types "$TYPES_F" --pile "$PILE_F" --bogus
assert_eq "2" "$RC" "an unknown flag exits 2"
assert_eq "jw-align.sh: unknown flag --bogus" "$ERR" "the unknown-flag message names the flag"

prep --types "$TYPES_F" --pile "$PILE_F" "$PILE_F"
assert_eq "2" "$RC" "a bare file name exits 2"

prep --types "$TYPES_F" --pile
assert_eq "2" "$RC" "a flag with no value exits 2"
assert_eq "jw-align.sh: --pile needs a file" "$ERR" "the no-value message names the flag"

prep --types "$TYPES_F" --pile "$T/absent.json"
assert_eq "2" "$RC" "a file that does not exist exits 2"
assert_eq "jw-align.sh: cannot read $T/absent.json" "$ERR" "the unreadable message names the file"

BAD_F=$(save bad.json '{"issues": ')
prep --types "$TYPES_F" --pile "$BAD_F"
assert_eq "2" "$RC" "a file that is not JSON exits 2"
assert_eq "jw-align.sh: $T/bad.json is not valid JSON" "$ERR" "the invalid message names the file"

: > "$T/empty.json"
prep --types "$TYPES_F" --pile "$T/empty.json"
assert_eq "2" "$RC" "an empty file exits 2"
assert_eq "jw-align.sh: $T/empty.json is empty" "$ERR" "the empty message names the file"

NOLIST_F=$(save nolist.json '{"unrelated": 1}')
prep --types "$TYPES_F" --pile "$NOLIST_F"
assert_eq "2" "$RC" "a pile file that holds no issue list exits 2"
assert_eq "jw-align.sh: a pile file must be an array, a nodes object, or a search response" "$ERR" \
  "the no-list message names the kind of file"

prep --types "$TYPES_F" --pile "$PILE_F" --ancestors "$NOLIST_F"
assert_eq "2" "$RC" "an ancestors file that holds no issue list exits 2"

align </dev/null
assert_eq "2" "$RC" "no subcommand exits 2"
case "$ERR" in
  *"jw-align.sh prepare"*) USAGE_HAS_PREPARE=yes ;;
  *) USAGE_HAS_PREPARE=no ;;
esac
assert_eq "yes" "$USAGE_HAS_PREPARE" "the usage lists prepare"

align_finish
