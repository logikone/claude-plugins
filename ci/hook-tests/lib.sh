#!/bin/bash
# Test helpers for hook contract tests.
# Sourced by run.sh; provides: assertion functions, fake-project fixtures,
# JSON-shape inspection.

set -euo pipefail

# ── State ──────────────────────────────────────────────────────────────
TESTS_RUN=0
TESTS_FAILED=0
FAILED_TESTS=()
SCENARIO_NAME=""
SCENARIO_FAILED=0

# Resolve repo paths once.
LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$LIB_DIR/../.." && pwd)"
HOOK_DIR="$REPO_ROOT/plugins/jira-workflow/hooks/scripts"

# Each test creates a temp project dir; track them for cleanup.
TMP_DIRS=()

cleanup_tmp_dirs() {
  for d in "${TMP_DIRS[@]:-}"; do
    [ -n "${d:-}" ] && [ -d "$d" ] && rm -rf "$d"
  done
  return 0
}
trap cleanup_tmp_dirs EXIT

# Build a template project once; copy it per-scenario for ~10x speedup.
TEMPLATE_DIR=""
ensure_template() {
  [ -n "$TEMPLATE_DIR" ] && return 0
  TEMPLATE_DIR=$(mktemp -d)
  TMP_DIRS+=("$TEMPLATE_DIR")
  (
    cd "$TEMPLATE_DIR"
    git init -q -b main >/dev/null
    git config user.email test@example.com
    git config user.name Test
    git config commit.gpgsign false
    git commit -q --allow-empty -m "initial"
    git update-ref refs/remotes/origin/main HEAD
  )
}

# ── Fixture builders ────────────────────────────────────────────────────

# Make a fresh git repo with optional .jira-workflow.json content.
# Echoes the temp dir path. Caller must capture it.
make_fake_project() {
  local config_json="${1:-}"
  local local_config_json="${2:-}"
  ensure_template
  local dir
  dir=$(mktemp -d)
  TMP_DIRS+=("$dir")
  # Copy the template, including .git, to skip the cost of `git init` + commit.
  ( cd "$TEMPLATE_DIR" && tar cf - . ) | ( cd "$dir" && tar xf - )
  if [ -n "$config_json" ]; then
    printf '%s' "$config_json" > "$dir/.jira-workflow.json"
  fi
  if [ -n "$local_config_json" ]; then
    printf '%s' "$local_config_json" > "$dir/.jira-workflow.local.json"
  fi
  echo "$dir"
}

# Switch the fake project to a named branch (created if absent).
checkout_branch() {
  local dir="$1"
  local branch="$2"
  (
    cd "$dir"
    git checkout -q -B "$branch" 2>/dev/null
  )
}

# Add a commit with a Jira-Issue: trailer.
add_commit_with_trailer() {
  local dir="$1"
  local key="$2"
  local subject="${3:-Add feature}"
  (
    cd "$dir"
    git commit -q --allow-empty -m "$subject

Jira-Issue: $key"
  )
}

# Build a bin directory that holds the tools the hooks use and no timeout.
# Stock macOS has no timeout, but Linux and Homebrew do, so shadowing it with a
# stub would not match that host. Echoes the directory. Use it as HOOK_PATH.
make_bin_without_timeout() {
  local bin tool path
  bin=$(mktemp -d)
  TMP_DIRS+=("$bin")
  for tool in git jq grep sort tr sed cat cut mkdir dirname find head rm sleep; do
    path=$(command -v "$tool") || continue
    case "$path" in /*) ln -s "$path" "$bin/$tool" ;; esac
  done
  echo "$bin"
}

# ── Hook invokers ───────────────────────────────────────────────────────

# Run a hook script with optional stdin. Captures stdout, stderr, exit.
# Wall-time measurement is opt-in via TIME_THIS_HOOK=1 (uses python3, slow).
# Sets globals: HOOK_STDOUT, HOOK_STDERR, HOOK_EXIT, HOOK_WALL_MS.
run_hook() {
  local hook_name="$1"
  local project_dir="$2"
  local stdin_payload="${3:-}"

  local out_f err_f
  out_f=$(mktemp)
  err_f=$(mktemp)
  TMP_DIRS+=("$out_f" "$err_f")

  local start_ms=0
  if [ "${TIME_THIS_HOOK:-0}" = "1" ]; then
    start_ms=$(python3 -c 'import time; print(int(time.time()*1000))')
  fi

  # Reset first. The assignments below run only on failure, so without this a
  # non-zero exit from one scenario leaks into every scenario after it.
  HOOK_EXIT=0
  local script="$HOOK_DIR/$hook_name"
  # HOOK_PATH, when set, replaces PATH for the hook alone. The runner keeps its
  # own tools. "$BASH" is absolute, so the lookup does not depend on HOOK_PATH.
  local -a path_env=()
  [ -n "${HOOK_PATH:-}" ] && path_env=(PATH="$HOOK_PATH")
  if [ -n "$stdin_payload" ]; then
    ( cd "$project_dir" && CLAUDE_PROJECT_DIR="$project_dir" env ${path_env[@]+"${path_env[@]}"} "$BASH" "$script" ) <<<"$stdin_payload" \
      >"$out_f" 2>"$err_f" || HOOK_EXIT=$?
  else
    ( cd "$project_dir" && CLAUDE_PROJECT_DIR="$project_dir" env ${path_env[@]+"${path_env[@]}"} "$BASH" "$script" ) </dev/null \
      >"$out_f" 2>"$err_f" || HOOK_EXIT=$?
  fi

  HOOK_WALL_MS=0
  if [ "${TIME_THIS_HOOK:-0}" = "1" ]; then
    local end_ms
    end_ms=$(python3 -c 'import time; print(int(time.time()*1000))')
    HOOK_WALL_MS=$((end_ms - start_ms))
  fi

  HOOK_STDOUT=$(cat "$out_f")
  HOOK_STDERR=$(cat "$err_f")
}

# ── Assertions ──────────────────────────────────────────────────────────

assert_eq() {
  local expected="$1" actual="$2" label="${3:-values}"
  if [ "$expected" = "$actual" ]; then
    return 0
  fi
  fail "$label: expected '$expected', got '$actual'"
}

assert_exit() {
  local expected="$1"
  if [ "${HOOK_EXIT:-?}" = "$expected" ]; then
    return 0
  fi
  fail "exit code: expected $expected, got $HOOK_EXIT (stderr=$HOOK_STDERR)"
}

assert_empty_stdout() {
  if [ -z "$HOOK_STDOUT" ]; then
    return 0
  fi
  fail "expected empty stdout, got: $HOOK_STDOUT"
}

assert_stdout_contains() {
  local needle="$1"
  if printf '%s' "$HOOK_STDOUT" | grep -qF -- "$needle"; then
    return 0
  fi
  fail "stdout does not contain '$needle'. Stdout: $HOOK_STDOUT"
}

assert_stdout_not_contains() {
  local needle="$1"
  if ! printf '%s' "$HOOK_STDOUT" | grep -qF -- "$needle"; then
    return 0
  fi
  fail "stdout unexpectedly contains '$needle'. Stdout: $HOOK_STDOUT"
}

assert_json_field() {
  local jq_path="$1"
  local expected="$2"
  local actual
  actual=$(printf '%s' "$HOOK_STDOUT" | jq -r "$jq_path" 2>/dev/null || echo "<jq-error>")
  if [ "$actual" = "$expected" ]; then
    return 0
  fi
  fail "JSON $jq_path: expected '$expected', got '$actual'. Stdout: $HOOK_STDOUT"
}

assert_json_field_contains() {
  local jq_path="$1"
  local needle="$2"
  local actual
  actual=$(printf '%s' "$HOOK_STDOUT" | jq -r "$jq_path" 2>/dev/null || echo "")
  if printf '%s' "$actual" | grep -qF -- "$needle"; then
    return 0
  fi
  fail "JSON $jq_path does not contain '$needle'. Got: $actual"
}

assert_under_ms() {
  local limit="$1"
  if [ "${HOOK_WALL_MS:-0}" -le "$limit" ]; then
    return 0
  fi
  fail "wall time ${HOOK_WALL_MS}ms exceeded ${limit}ms"
}

# ── Test runner ─────────────────────────────────────────────────────────

scenario() {
  SCENARIO_NAME="$1"
  SCENARIO_FAILED=0
  TESTS_RUN=$((TESTS_RUN + 1))
}

# Records a failure and returns 0. A non-zero return would stop the whole run
# under `set -e`, which hides every scenario after the first failure. A
# scenario counts once however many of its assertions fail; each failed
# assertion still prints its own line.
fail() {
  if [ "$SCENARIO_FAILED" -eq 0 ]; then
    SCENARIO_FAILED=1
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
  FAILED_TESTS+=("$SCENARIO_NAME: $*")
  printf "  ✗ %s — %s\n" "$SCENARIO_NAME" "$*" >&2
  return 0
}

# Reports a pass only when no assertion in this scenario failed.
pass() {
  if [ "$SCENARIO_FAILED" -eq 0 ]; then
    printf "  ✓ %s\n" "$SCENARIO_NAME"
  fi
}

print_summary() {
  echo ""
  echo "─────────────────────────────────────────"
  echo "Tests run:    $TESTS_RUN"
  echo "Tests failed: $TESTS_FAILED"
  if [ "$TESTS_FAILED" -gt 0 ]; then
    echo ""
    echo "Failures:"
    for f in "${FAILED_TESTS[@]}"; do
      echo "  - $f"
    done
    return 1
  fi
  echo "All tests passed."
  return 0
}
