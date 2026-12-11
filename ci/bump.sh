#!/usr/bin/env bash
# ci/bump.sh — bump one plugin's version in plugin.json and in marketplace.json together.
# A plugin that ships a Codex manifest (.codex-plugin/plugin.json) gets the same version there.
#
#   ci/bump.sh <plugin> <patch|minor|major|X.Y.Z> [--dry-run]
#
# The script edits only the version line of each file, so no other byte changes.
# It refuses to run when the files disagree, or when an explicit version is not
# greater than the current one. It prints "<plugin>: <old> -> <new>" and writes
# nothing when --dry-run is set.
#
# PLUGINS_DIR and MARKETPLACE_JSON override the file locations. The self-test uses them.
#
# Exit codes: 0 bumped, 1 refused or failed, 2 usage error.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

PLUGINS_DIR="${PLUGINS_DIR:-$(cd "$SCRIPT_DIR/.." && pwd)/plugins}"
MARKETPLACE_JSON="${MARKETPLACE_JSON:-$(cd "$SCRIPT_DIR/.." && pwd)/.claude-plugin/marketplace.json}"
# Global, so the EXIT trap can still read them after main returns.
tmp_plugin=""
tmp_market=""
tmp_codex=""
SEMVER_RE='^[0-9]+\.[0-9]+\.[0-9]+$'

usage() {
  echo "usage: ci/bump.sh <plugin> <patch|minor|major|X.Y.Z> [--dry-run]" >&2
  exit 2
}

die() { echo "ERROR: $*" >&2; exit 1; }

# semver_gt A B: succeed when A is strictly greater than B.
semver_gt() {
  local -a n o
  IFS='.' read -ra n <<< "$1"
  IFS='.' read -ra o <<< "$2"
  local i
  for i in 0 1 2; do
    (( ${n[$i]} > ${o[$i]} )) && return 0
    (( ${n[$i]} < ${o[$i]} )) && return 1
  done
  return 1
}

# next_version CURRENT KIND: print the bumped version.
next_version() {
  local -a v
  IFS='.' read -ra v <<< "$1"
  case "$2" in
    patch) echo "${v[0]}.${v[1]}.$((v[2] + 1))" ;;
    minor) echo "${v[0]}.$((v[1] + 1)).0" ;;
    major) echo "$((v[0] + 1)).0.0" ;;
  esac
}

# set_plugin_version FILE NEW: print FILE with the first top-level "version" line replaced.
set_plugin_version() {
  awk -v new="$2" '
    !done && /^  "version"[[:space:]]*:[[:space:]]*"[^"]*"/ {
      sub(/"version"[[:space:]]*:[[:space:]]*"[^"]*"/, "\"version\": \"" new "\"")
      done = 1
    }
    { print }
    END { if (!done) exit 3 }
  ' "$1"
}

# set_marketplace_version FILE PLUGIN NEW: print FILE with the version line of the named
# plugin entry replaced. The entry starts at its "name" line and ends at its first "version".
set_marketplace_version() {
  awk -v plugin="$2" -v new="$3" '
    $0 ~ "\"name\"[[:space:]]*:[[:space:]]*\"" plugin "\"" { inside = 1 }
    inside && !done && /"version"[[:space:]]*:[[:space:]]*"[^"]*"/ {
      sub(/"version"[[:space:]]*:[[:space:]]*"[^"]*"/, "\"version\": \"" new "\"")
      done = 1
    }
    { print }
    END { if (!done) exit 3 }
  ' "$1"
}

main() {
  local plugin="" kind="" dry=false arg
  for arg in "$@"; do
    case "$arg" in
      --dry-run) dry=true ;;
      -*) usage ;;
      *) if [[ -z "$plugin" ]]; then plugin="$arg"; elif [[ -z "$kind" ]]; then kind="$arg"; else usage; fi ;;
    esac
  done
  [[ -n "$plugin" && -n "$kind" ]] || usage
  case "$kind" in
    patch | minor | major) ;;
    *) [[ "$kind" =~ $SEMVER_RE ]] || usage ;;
  esac

  require_jq
  local manifest="$PLUGINS_DIR/$plugin/.claude-plugin/plugin.json"
  [[ -f "$manifest" ]] || die "no plugin named '$plugin': $manifest does not exist"
  [[ -f "$MARKETPLACE_JSON" ]] || die "$MARKETPLACE_JSON does not exist"

  local codex="$PLUGINS_DIR/$plugin/.codex-plugin/plugin.json"
  local current market
  current="$(jq_get "$manifest" '.version')"
  market="$(jq -r --arg name "$plugin" '.plugins[] | select(.name == $name) | .version // empty' "$MARKETPLACE_JSON")"
  [[ -n "$market" ]] || die "marketplace.json has no entry for '$plugin'"
  [[ "$current" =~ $SEMVER_RE ]] || die "plugin.json version '$current' is not X.Y.Z"
  [[ "$current" == "$market" ]] \
    || die "plugin.json version '$current' != marketplace.json version '$market'; fix the drift first"
  if [[ -f "$codex" ]]; then
    local codex_version; codex_version="$(jq_get "$codex" '.version')"
    [[ "$current" == "$codex_version" ]] \
      || die "plugin.json version '$current' != Codex manifest version '$codex_version'; fix the drift first"
  fi

  local new="$kind"
  case "$kind" in
    patch | minor | major) new="$(next_version "$current" "$kind")" ;;
    *) semver_gt "$new" "$current" || die "version '$new' is not greater than '$current'" ;;
  esac

  tmp_plugin="$(mktemp)"
  tmp_market="$(mktemp)"
  tmp_codex="$(mktemp)"
  trap 'rm -f "${tmp_plugin:-}" "${tmp_market:-}" "${tmp_codex:-}"' EXIT
  set_plugin_version "$manifest" "$new" > "$tmp_plugin" || die "no version line found in $manifest"
  set_marketplace_version "$MARKETPLACE_JSON" "$plugin" "$new" > "$tmp_market" \
    || die "no version line found for '$plugin' in $MARKETPLACE_JSON"
  if [[ -f "$codex" ]]; then
    set_plugin_version "$codex" "$new" > "$tmp_codex" || die "no version line found in $codex"
  fi

  # Check the result before it replaces anything.
  [[ "$(jq_get "$tmp_plugin" '.version')" == "$new" ]] || die "plugin.json edit did not take"
  [[ "$(jq -r --arg name "$plugin" '.plugins[] | select(.name == $name) | .version' "$tmp_market")" == "$new" ]] \
    || die "marketplace.json edit did not take"
  if [[ -f "$codex" ]]; then
    [[ "$(jq_get "$tmp_codex" '.version')" == "$new" ]] || die "Codex manifest edit did not take"
  fi

  if [[ "$dry" == "true" ]]; then
    echo "$plugin: $current -> $new (dry run, nothing written)"
    return 0
  fi
  cat "$tmp_plugin" > "$manifest"
  cat "$tmp_market" > "$MARKETPLACE_JSON"
  if [[ -f "$codex" ]]; then cat "$tmp_codex" > "$codex"; fi
  echo "$plugin: $current -> $new"
}

main "$@"
