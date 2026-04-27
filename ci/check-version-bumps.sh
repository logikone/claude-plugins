#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

PLUGINS_DIR="${PLUGINS_DIR:-$(cd "$SCRIPT_DIR/.." && pwd)/plugins}"
STRICT_MODE="${STRICT_MODE:-false}"
EMPTY_TREE="4b825dc642cb6eb9a060e54bf8d69288fbee4904"

require_jq

# Pure-bash semver comparison: returns 0 (true) if $1 > $2
semver_gt() {
  local newer="$1" older="$2"
  local -a n o
  IFS='.' read -ra n <<< "$newer"
  IFS='.' read -ra o <<< "$older"
  for i in 0 1 2; do
    local nv="${n[$i]:-0}" ov="${o[$i]:-0}"
    (( nv > ov )) && return 0
    (( nv < ov )) && return 1
  done
  return 1  # equal, not strictly greater
}

get_base_sha() {
  if [[ "${GITHUB_EVENT_NAME:-}" == "pull_request" ]]; then
    git merge-base HEAD "origin/${GITHUB_BASE_REF:-main}"
  elif git rev-parse HEAD~1 &>/dev/null 2>&1; then
    git rev-parse HEAD~1
  else
    echo "$EMPTY_TREE"
  fi
}

check_plugin() {
  local plugin_dir="$1"
  # Resolve symlinks so the path matches git rev-parse --show-toplevel (e.g. /private/var on macOS)
  plugin_dir="$(cd "$plugin_dir" && pwd -P)"
  local plugin_name; plugin_name="$(basename "$plugin_dir")"

  local repo_root; repo_root="$(git rev-parse --show-toplevel)"
  local rel_path="${plugin_dir#$repo_root/}"
  local manifest="$rel_path/.claude-plugin/plugin.json"

  local base_sha; base_sha="$(get_base_sha)"

  local changed
  changed="$(git diff --name-only "$base_sha" HEAD -- "$rel_path/" 2>/dev/null || true)"
  [[ -n "$changed" ]] || return 0

  local current_version; current_version="$(jq_get "$manifest" '.version')"

  local base_version
  base_version="$(git show "${base_sha}:${manifest}" 2>/dev/null \
    | jq -r '.version // empty' 2>/dev/null || true)"

  if [[ -z "$base_version" ]]; then
    pass "[$plugin_name] new plugin introduced at version $current_version"
    return
  fi

  if [[ "$current_version" == "$base_version" ]]; then
    local msg="[$plugin_name] files changed but version is still $current_version — bump required"
    if [[ "$STRICT_MODE" == "true" ]]; then
      fail "$msg"
    else
      warn "$msg"
    fi
    return
  fi

  if ! [[ "$current_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    fail "[$plugin_name] new version '$current_version' is not valid semver (X.Y.Z)"
    return
  fi

  if ! semver_gt "$current_version" "$base_version"; then
    fail "[$plugin_name] new version '$current_version' is not greater than base version '$base_version'"
    return
  fi

  pass "[$plugin_name] version bumped $base_version → $current_version"
}

main() {
  [[ -d "$PLUGINS_DIR" ]] || exit 0

  for plugin_dir in "$PLUGINS_DIR"/*/; do
    [[ -d "$plugin_dir" ]] || continue
    check_plugin "$plugin_dir"
  done

  [[ $FAILED -eq 0 ]] || exit 1
}

main "$@"
