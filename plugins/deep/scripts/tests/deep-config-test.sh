#!/usr/bin/env bash
# Unit tests for deep-config.sh — the skill-facing config resolver.
set -uo pipefail

DEEP_CONFIG="$(cd "$(dirname "$0")/.." && pwd)/deep-config.sh"
PASS=0
FAIL=0

# Runs deep-config.sh against a throwaway project root. Pass "-" for a config
# file that should not exist.
run_cfg() {
  local shared="$1" local_cfg="$2"; shift 2
  local tmpdir out rc
  tmpdir=$(mktemp -d)
  [[ "$shared" != "-" ]] && printf '%s' "$shared" > "$tmpdir/deep.json"
  [[ "$local_cfg" != "-" ]] && printf '%s' "$local_cfg" > "$tmpdir/deep.local.json"
  out=$(CLAUDE_PROJECT_DIR="$tmpdir" bash "$DEEP_CONFIG" "$@" 2>/dev/null)
  rc=$?
  rm -rf "$tmpdir"
  printf '%s' "$out"
  # Callers capture this via `RC=$?` after the command substitution; a
  # subshell cannot set RC in the caller directly.
  return $rc
}

check() {
  local name="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  OK  $name"
    ((PASS++)) || true
  else
    echo "FAIL  $name — expected '$expected', got '$actual'"
    ((FAIL++)) || true
  fi
}

RC=0

# --- defaults ---------------------------------------------------------------

OUT=$(run_cfg - - get output_dir); RC=$?
check "output_dir defaults to research" "research" "$OUT"

OUT=$(run_cfg - - get default_depth); RC=$?
check "default_depth defaults to standard" "standard" "$OUT"

OUT=$(run_cfg - - get live_search_default); RC=$?
check "live_search_default defaults to false" "false" "$OUT"

# --- merge semantics --------------------------------------------------------

OUT=$(run_cfg '{"output_dir":"shared-dir"}' '{"output_dir":"local-dir"}' get output_dir); RC=$?
check "local file overrides shared" "local-dir" "$OUT"

OUT=$(run_cfg '{"output_dir":"shared-dir"}' '{"default_depth":"comprehensive"}' get output_dir); RC=$?
check "shared key survives an unrelated local key" "shared-dir" "$OUT"

OUT=$(run_cfg '{"default_depth":"comprehensive"}' '-' get default_depth); RC=$?
check "shared default_depth is honored" "comprehensive" "$OUT"

# A false value is a value, not a miss — this is the trap that a naive
# `if [ -z "$v" ]` presence check falls into.
OUT=$(run_cfg '{"live_search_default":true}' '{"live_search_default":false}' get live_search_default); RC=$?
check "local false overrides shared true" "false" "$OUT"
check "get exits 0 for a false value" "0" "$RC"

# --- malformed input --------------------------------------------------------

OUT=$(run_cfg 'not json at all' - get output_dir); RC=$?
check "corrupt shared config falls back to defaults" "research" "$OUT"

OUT=$(run_cfg '{"output_dir":"shared-dir"}' 'not json' get output_dir); RC=$?
check "corrupt local config leaves shared intact" "shared-dir" "$OUT"

# --- get --------------------------------------------------------------------

OUT=$(run_cfg - - get nonexistent_key); RC=$?
check "get exits 1 on an unknown key" "1" "$RC"
check "get prints nothing on an unknown key" "" "$OUT"

# --- resolve-depth ----------------------------------------------------------

OUT=$(run_cfg '{"default_depth":"comprehensive"}' - resolve-depth); RC=$?
check "resolve-depth with no flag reads config" "comprehensive" "$OUT"

OUT=$(run_cfg '{"default_depth":"comprehensive"}' - resolve-depth standard); RC=$?
check "resolve-depth flag beats config" "standard" "$OUT"

OUT=$(run_cfg - - resolve-depth ""); RC=$?
check "empty depth argument means no flag" "standard" "$OUT"

OUT=$(run_cfg - - resolve-depth shallow); RC=$?
check "resolve-depth exits 2 on an invalid value" "2" "$RC"

OUT=$(run_cfg '{"default_depth":"deep"}' - resolve-depth); RC=$?
check "an invalid configured depth is rejected too" "2" "$RC"

# --- resolve-live -----------------------------------------------------------

OUT=$(run_cfg '{"live_search_default":true}' - resolve-live); RC=$?
check "resolve-live with no flag reads config" "true" "$OUT"

OUT=$(run_cfg '{"live_search_default":true}' - resolve-live false); RC=$?
check "resolve-live flag beats config" "false" "$OUT"

OUT=$(run_cfg - - resolve-live maybe); RC=$?
check "resolve-live exits 2 on an invalid value" "2" "$RC"

# --- output-dir -------------------------------------------------------------

TMPDIR_ABS=$(mktemp -d)
printf '%s' '{"output_dir":"artifacts"}' > "$TMPDIR_ABS/deep.json"
OUT=$(CLAUDE_PROJECT_DIR="$TMPDIR_ABS" bash "$DEEP_CONFIG" output-dir 2>/dev/null)
check "output-dir resolves relative paths against the project root" "$TMPDIR_ABS/artifacts" "$OUT"

printf '%s' '{"output_dir":"/var/tmp/deep-abs"}' > "$TMPDIR_ABS/deep.json"
OUT=$(CLAUDE_PROJECT_DIR="$TMPDIR_ABS" bash "$DEEP_CONFIG" output-dir 2>/dev/null)
check "output-dir leaves absolute paths alone" "/var/tmp/deep-abs" "$OUT"

# Config lives at the project root, not the caller's cwd — reading it
# CWD-relative was the original bug this script exists to fix.
printf '%s' '{"output_dir":"from-root"}' > "$TMPDIR_ABS/deep.json"
mkdir -p "$TMPDIR_ABS/nested/deeper"
OUT=$(cd "$TMPDIR_ABS/nested/deeper" && CLAUDE_PROJECT_DIR="$TMPDIR_ABS" bash "$DEEP_CONFIG" get output_dir 2>/dev/null)
check "config resolves from the project root, not the cwd" "from-root" "$OUT"
rm -rf "$TMPDIR_ABS"

# --- usage ------------------------------------------------------------------

OUT=$(run_cfg - - get); RC=$?
check "get with no key is a usage error" "2" "$RC"

OUT=$(run_cfg - - bogus-command); RC=$?
check "an unknown command is a usage error" "2" "$RC"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
