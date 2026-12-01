#!/usr/bin/env bash
# Unit tests for scripts/jw-gh-evidence.sh — the merged-PR DoD-evidence
# lookup used by jira-done. The invariant that matters most: "gh is broken"
# (exit 2) must never look like "no merged PR" (exit 1) to a caller.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
EVIDENCE="$PLUGIN_DIR/jw-gh-evidence.sh"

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

# Writes a stub `gh` on $WORK/bin and puts it first on PATH. $1 is the stub
# script body (a case statement keyed on whether --search or --head was
# passed goes in the body).
stub_gh() {
  mkdir -p "$WORK/bin"
  cat > "$WORK/bin/gh" <<EOF
#!/usr/bin/env bash
$1
EOF
  chmod +x "$WORK/bin/gh"
}

evidence() {
  local out rc
  out=$(PATH="$WORK/bin:$PATH" bash "$EVIDENCE" "$@" 2>/dev/null)
  rc=$?
  printf '%s' "$out"
  return $rc
}

# --- gh missing ---------------------------------------------------------------

new_root
# Build a PATH that holds the tools the script needs and no gh. Hosts differ on
# where gh lives (CI runners ship it in /usr/bin), so a fixed PATH is not enough.
mkdir -p "$WORK/nogh"
for tool in jq git cat rm mktemp dirname; do
  path=$(command -v "$tool") || continue
  case "$path" in /*) ln -s "$path" "$WORK/nogh/$tool" ;; esac
done
err=$(PATH="$WORK/nogh" "$BASH" "$EVIDENCE" PROJ-1 2>&1 >/dev/null); RC=$?
assert_eq "2/missing" "$RC/$([[ "$err" == *"gh not installed"* ]] && echo missing || echo "$err")" \
  "an absent gh is exit 2 with a 'not installed' message, not exit 1"
rm -rf "$WORK"

# --- issue-key search finds a merged PR ---------------------------------------

new_root
stub_gh '
if [[ "$*" == *"--search"* ]]; then
  echo '"'"'[{"number":42,"title":"Fix thing","url":"https://example/pr/42"}]'"'"'
else
  echo "[]"
fi'
out=$(evidence PROJ-1); RC=$?
assert_eq "0" "$RC" "a merged PR found by issue-key search is exit 0"
assert_eq "42" "$(jq -r '.number' <<<"$out")" "the found PR's number is printed"
rm -rf "$WORK"

# --- issue-key search empty, branch fallback finds ----------------------------

new_root
stub_gh '
if [[ "$*" == *"--search"* ]]; then
  echo "[]"
elif [[ "$*" == *"--head"* ]]; then
  echo '"'"'[{"number":7,"title":"Branch match","url":"https://example/pr/7"}]'"'"'
fi'
(cd "$WORK" && git init -q && git checkout -q -b some-branch 2>/dev/null || true)
out=$(cd "$WORK" && PATH="$WORK/bin:$PATH" bash "$EVIDENCE" PROJ-1 2>/dev/null); RC=$?
assert_eq "0" "$RC" "a merged PR found by the branch fallback is exit 0"
assert_eq "7" "$(jq -r '.number' <<<"$out")" "the branch-matched PR's number is printed"
out=$(cd "$WORK" && JW_GH_KEY_ONLY=1 evidence PROJ-2); RC=$?
assert_eq "1/" "$RC/$out" "a sibling lookup cannot use the checked-out branch's PR"
rm -rf "$WORK"

# --- neither lookup finds anything --------------------------------------------

new_root
stub_gh 'echo "[]"'
out=$(cd "$WORK" && PATH="$WORK/bin:$PATH" bash "$EVIDENCE" PROJ-1 2>/dev/null); RC=$?
assert_eq "1" "$RC" "no merged PR either way is exit 1, not exit 2"
assert_eq "" "$out" "exit 1 prints nothing on stdout"
rm -rf "$WORK"

# --- gh call itself fails (auth error) ----------------------------------------

new_root
stub_gh 'echo "error: not authenticated" >&2; exit 1'
out=$(evidence PROJ-1); RC=$?
assert_eq "2" "$RC" "a failed gh call is exit 2, never mistaken for exit 1"
rm -rf "$WORK"

# --- gh succeeds but its output is not usable ---------------------------------
# A warning on stderr is not part of the answer. Reading stderr as JSON turned
# a found PR into "no merged PR", the opposite of the truth.

new_root
stub_gh '
echo "warning: a newer gh release is available" >&2
if [[ "$*" == *"--search"* ]]; then
  echo '"'"'[{"number":42,"title":"Fix thing","url":"https://example/pr/42"}]'"'"'
fi'
out=$(evidence PROJ-1); RC=$?
assert_eq "0/42" "$RC/$(jq -r '.number' <<<"$out" 2>/dev/null)" "a stderr warning does not hide a merged PR"
rm -rf "$WORK"

new_root
stub_gh 'echo "this is not json"'
out=$(cd "$WORK" && PATH="$WORK/bin:$PATH" bash "$EVIDENCE" PROJ-1 2>/dev/null); RC=$?
assert_eq "2/" "$RC/$out" "gh output that is not a JSON array is exit 2, not exit 1"
rm -rf "$WORK"

# --- outside a git repo: branch fallback is skipped, not an error ------------

new_root
stub_gh '
if [[ "$*" == *"--search"* ]]; then
  echo "[]"
fi'
out=$(cd "$WORK" && PATH="$WORK/bin:$PATH" bash "$EVIDENCE" PROJ-1 2>/dev/null); RC=$?
assert_eq "1" "$RC" "no git repo for the branch fallback still exits 1, not 2"
rm -rf "$WORK"

# --- usage ---------------------------------------------------------------------

new_root
out=$(evidence); RC=$?
assert_eq "2" "$RC" "a missing issue-key argument is a usage error"
rm -rf "$WORK"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
