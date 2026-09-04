#!/bin/bash
# deep-config.sh — resolved settings for the deep plugin's skills.
#
# Merges deep.json (shared, committed) with deep.local.json (per-developer,
# gitignored); local wins. Both files are resolved from the project root, not
# the caller's working directory, so a skill invoked from a subdirectory reads
# the same config as one invoked from the root.
#
# Exit codes: 0 ok, 1 unknown key or missing value, 2 usage or validation error.

set -euo pipefail

# A presence-only check (command -v) is not enough: a jq that exists on PATH
# but fails to run (wrong arch, broken shim) must be caught too, so this
# actually invokes jq rather than just looking it up.
if ! jq -n '.' >/dev/null 2>&1; then
  echo "deep-config: jq is required but is missing or not working on PATH" >&2
  exit 2
fi

_deep_find_root() {
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then
    printf '%s\n' "$CLAUDE_PROJECT_DIR"
    return 0
  fi
  local git_root
  if git_root=$(git rev-parse --show-toplevel 2>/dev/null); then
    printf '%s\n' "$git_root"
    return 0
  fi
  pwd
}

DEEP_ROOT=$(_deep_find_root)
_shared="$DEEP_ROOT/deep.json"
_local="$DEEP_ROOT/deep.local.json"

# Merged config as JSON, every documented key present and defaulted.
deep_merged_config() {
  local shared_json="{}" local_json="{}"
  if [ -f "$_shared" ]; then shared_json=$(jq '.' "$_shared" 2>/dev/null || echo '{}'); fi
  if [ -f "$_local" ]; then local_json=$(jq '.' "$_local" 2>/dev/null || echo '{}'); fi

  jq -n --argjson s "$shared_json" --argjson l "$local_json" '
    ($s * $l) as $m
    | $m
    + {
        output_dir:          (if (($m.output_dir // "") | length) > 0 then $m.output_dir else "research" end),
        default_depth:       (if (($m.default_depth // "") | length) > 0 then $m.default_depth else "standard" end),
        live_search_default: (($m.live_search_default // false) | if . == true or . == "true" then true else false end)
      }
  '
}

# Absolute path of the output directory. Relative output_dir values resolve
# against the project root; an absolute one is used as given.
deep_output_dir() {
  local dir
  dir=$(deep_merged_config | jq -r '.output_dir')
  case "$dir" in
    /*) printf '%s\n' "$dir" ;;
    *)  printf '%s\n' "$DEEP_ROOT/$dir" ;;
  esac
}

_get() {
  local key="$1" merged
  merged=$(deep_merged_config)
  if ! printf '%s' "$merged" | jq -e --arg k "$key" 'has($k) and (.[$k] != null)' >/dev/null; then
    echo "deep-config: no value for key '$key'" >&2
    exit 1
  fi
  printf '%s' "$merged" | jq -r --arg k "$key" '
    .[$k] | if type == "array" then .[] else . end
  '
}

# Flag value wins, then config, then the built-in default. An empty argument
# means "no flag given" so callers can pass "$DEPTH_FLAG" unquoted-safe.
_resolve_depth() {
  local value="${1:-}"
  if [ -z "$value" ]; then
    value=$(deep_merged_config | jq -r '.default_depth')
  fi
  case "$value" in
    standard|comprehensive) printf '%s\n' "$value" ;;
    *)
      echo "deep-config: invalid depth '$value' (expected standard or comprehensive)" >&2
      exit 2
      ;;
  esac
}

_resolve_live() {
  local value="${1:-}"
  if [ -z "$value" ]; then
    value=$(deep_merged_config | jq -r '.live_search_default')
  fi
  case "$value" in
    true|yes|1)  printf 'true\n' ;;
    false|no|0)  printf 'false\n' ;;
    *)
      echo "deep-config: invalid live value '$value' (expected true or false)" >&2
      exit 2
      ;;
  esac
}

_usage() {
  cat >&2 <<'EOF'
usage: deep-config.sh [<command>]
  (no command)              print the merged config as JSON
  get <key>                 print one value; exit 1 if unset
  output-dir                print the absolute output directory
  resolve-depth [value]     value, else config, else standard; exit 2 if invalid
  resolve-live [value]      value, else config, else false; exit 2 if invalid
EOF
  exit 2
}

# Sourcing this file exposes deep_merged_config/deep_output_dir/DEEP_ROOT
# without running the dispatch below — deep-artifact.sh relies on that.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    "")             deep_merged_config ;;
    get)            [ $# -eq 2 ] || _usage; _get "$2" ;;
    output-dir)     deep_output_dir ;;
    resolve-depth)  [ $# -le 2 ] || _usage; _resolve_depth "${2:-}" ;;
    resolve-live)   [ $# -le 2 ] || _usage; _resolve_live "${2:-}" ;;
    *)              _usage ;;
  esac
fi
