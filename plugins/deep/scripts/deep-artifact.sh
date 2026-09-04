#!/bin/bash
# deep-artifact.sh — slug derivation, artifact paths, and safe writes for the
# deep plugin's profession profiles and research reports.
#
# Every subcommand that reads or writes an artifact takes a FILE PATH, not a
# slug: `--from <profile.json>` lets a user point at a profile outside
# <output_dir>, and a slug would resolve the wrong file. `path` is the only
# slug-to-path conversion.
#
# jq filters are single-quoted on purpose: $b, $v and friends are jq variables
# bound with --arg, not shell expansions. The directive must precede the first
# command to apply file-wide.
# shellcheck disable=SC2016

# shellcheck source=./deep-config.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/deep-config.sh"

set -euo pipefail

_today() { date -u +%Y-%m-%d; }

# Atomic write: never leave a half-written artifact behind on interrupt.
_atomic_write() {
  local target="$1" content="$2" tmp
  mkdir -p "$(dirname "$target")"
  tmp=$(mktemp "${target}.XXXXXX")
  printf '%s\n' "$content" > "$tmp"
  mv "$tmp" "$target"
}

_slug() {
  printf '%s\n' "$1" \
    | tr '[:upper:]' '[:lower:]' \
    | sed -e 's/[^a-z0-9]/-/g' -e 's/--*/-/g' -e 's/^-//' -e 's/-$//'
}

_path() {
  local kind="$1" slug="$2" out
  out=$(deep_output_dir)
  case "$kind" in
    profile)    printf '%s\n' "$out/$slug.json" ;;
    persona)    printf '%s\n' "$out/$slug-persona.md" ;;
    blueprint)  printf '%s\n' "$out/$slug-blueprint.md" ;;
    checklists) printf '%s\n' "$out/$slug-checklists.md" ;;
    report)     printf '%s\n' "$out/research/$slug.json" ;;
    report-md)  printf '%s\n' "$out/research/$slug.md" ;;
    *)
      echo "deep-artifact: unknown path kind '$kind'" >&2
      exit 2
      ;;
  esac
}

# Where a generated component lands. Four destinations write and one does
# not: `none` is deep-generate's "display only" option, which has no path by
# definition. Paths are absolute, matching `path`.
_component_path() {
  local kind="$1" type="$2" slug="$3" name="${4:-}" base
  case "$kind" in
    plugin)
      if [ -z "$name" ]; then
        echo "deep-artifact: destination 'plugin' needs a plugin name" >&2
        exit 2
      fi
      base="$DEEP_ROOT/plugins/$name"
      if [ ! -d "$base" ]; then
        echo "deep-artifact: no plugin directory at '$base'" >&2
        exit 2
      fi
      ;;
    project) base="$DEEP_ROOT/.claude" ;;
    user)    base="$HOME/.claude" ;;
    path)
      if [ -z "$name" ]; then
        echo "deep-artifact: destination 'path' needs a directory" >&2
        exit 2
      fi
      case "$name" in
        /*) base="$name" ;;
        *)  base="$DEEP_ROOT/$name" ;;
      esac
      ;;
    none)
      echo "deep-artifact: destination 'none' writes nothing — do not ask for a path" >&2
      exit 2
      ;;
    *)
      echo "deep-artifact: unknown destination kind '$kind'" >&2
      exit 2
      ;;
  esac

  # A named directory is the destination itself; the others have the
  # conventional agents/ skills/ references/ layout underneath them.
  if [ "$kind" = "path" ]; then
    case "$type" in
      agent|reference) printf '%s\n' "$base/$slug.md" ;;
      skill)           printf '%s\n' "$base/$slug/SKILL.md" ;;
      *)
        echo "deep-artifact: unknown component type '$type'" >&2
        exit 2
        ;;
    esac
    return 0
  fi

  case "$type" in
    agent)     printf '%s\n' "$base/agents/$slug.md" ;;
    skill)     printf '%s\n' "$base/skills/$slug/SKILL.md" ;;
    reference) printf '%s\n' "$base/references/$slug.md" ;;
    *)
      echo "deep-artifact: unknown component type '$type'" >&2
      exit 2
      ;;
  esac
}

# Exit 0 and print generated_at when a usable artifact exists. A missing or
# corrupt file is a miss, not an error — the caller regenerates either way.
_check() {
  local file="$1"
  [ -f "$file" ] || exit 1
  local parsed
  parsed=$(jq -e '.' "$file" 2>/dev/null) || exit 1
  printf '%s' "$parsed" | jq -r '.generated_at // "unknown"'
}

_read_artifact() {
  local file="$1"
  if [ ! -f "$file" ]; then
    echo "deep-artifact: no artifact at '$file' — run init first" >&2
    exit 1
  fi
  jq -e '.' "$file" 2>/dev/null || {
    echo "deep-artifact: '$file' is not valid JSON" >&2
    exit 1
  }
}

_init() {
  local file="$1" profession="$2" slug="$3" live="${4:-false}"
  if [ -f "$file" ]; then
    echo "deep-artifact: '$file' already exists — use put-block or write" >&2
    exit 1
  fi
  local live_json=false
  if [ "$live" = "true" ]; then live_json=true; fi
  local content
  content=$(jq -n \
    --arg profession "$profession" \
    --arg slug "$slug" \
    --arg now "$(_today)" \
    --argjson live "$live_json" \
    '{profession: $profession, slug: $slug, generated_at: $now, live_search_used: $live}')
  _atomic_write "$file" "$content"
}

# Replace one top-level block, preserving every sibling block. This is the
# read-modify-write that hand-rolled prose kept getting wrong.
_put_block() {
  local file="$1" block="$2" json="$3"
  if ! printf '%s' "$json" | jq -e '.' >/dev/null 2>&1; then
    echo "deep-artifact: block value is not valid JSON" >&2
    exit 2
  fi
  local updated
  updated=$(_read_artifact "$file" | jq \
    --arg b "$block" \
    --argjson v "$json" \
    --arg now "$(_today)" \
    '.[$b] = $v | .generated_at = $now')
  _atomic_write "$file" "$updated"
}

# Merge a single named task into checklists.common_tasks without touching
# daily_excellence or the other tasks — the `--task` path in deep-checklist.
_put_task() {
  local file="$1" name="$2" json="$3"
  if ! printf '%s' "$json" | jq -e 'type == "array"' >/dev/null 2>&1; then
    echo "deep-artifact: task steps must be a JSON array" >&2
    exit 2
  fi
  local updated
  updated=$(_read_artifact "$file" | jq \
    --arg n "$name" \
    --argjson v "$json" \
    --arg now "$(_today)" \
    '.checklists.daily_excellence //= []
     | setpath(["checklists","common_tasks",$n]; $v)
     | .generated_at = $now')
  _atomic_write "$file" "$updated"
}

# Shallow top-level merge: overwrite the given keys, leave every other key
# alone. This is the "refresh the foundation, keep the generated sections"
# path in deep:profession.
_merge() {
  local file="$1" json="$2"
  if ! printf '%s' "$json" | jq -e 'type == "object"' >/dev/null 2>&1; then
    echo "deep-artifact: merge value must be a JSON object" >&2
    exit 2
  fi
  local updated
  updated=$(_read_artifact "$file" | jq \
    --argjson v "$json" \
    --arg now "$(_today)" \
    '. + $v | .generated_at = $now')
  _atomic_write "$file" "$updated"
}

_write() {
  local file="$1" json="$2"
  if ! printf '%s' "$json" | jq -e 'type == "object"' >/dev/null 2>&1; then
    echo "deep-artifact: artifact must be a JSON object" >&2
    exit 2
  fi
  _atomic_write "$file" "$(printf '%s' "$json" | jq '.')"
}

_usage() {
  cat >&2 <<'EOF'
usage: deep-artifact.sh <command> [args]
  slug <text>                               derive the canonical slug
  path <kind> <slug>                        profile|persona|blueprint|checklists|report|report-md
  component-path <kind> <type> <slug> [name]
                                            plugin|project|user|path|none x agent|skill|reference
  check <file>                              print generated_at; exit 1 on miss
  init <file> <profession> <slug> [live]    write a minimal artifact; exit 1 if it exists
  put-block <file> <block> <json>           replace one block, keep the siblings
  put-task <file> <name> <json-array>       merge one checklists.common_tasks entry
  merge <file> <json>                       overwrite the given top-level keys only
  write <file> <json>                       replace the whole artifact
EOF
  exit 2
}

case "${1:-}" in
  slug)       [ $# -eq 2 ] || _usage; _slug "$2" ;;
  path)       [ $# -eq 3 ] || _usage; _path "$2" "$3" ;;
  component-path) [ $# -ge 4 ] && [ $# -le 5 ] || _usage; _component_path "$2" "$3" "$4" "${5:-}" ;;
  check)      [ $# -eq 2 ] || _usage; _check "$2" ;;
  init)       [ $# -ge 4 ] && [ $# -le 5 ] || _usage; _init "$2" "$3" "$4" "${5:-false}" ;;
  put-block)  [ $# -eq 4 ] || _usage; _put_block "$2" "$3" "$4" ;;
  put-task)   [ $# -eq 4 ] || _usage; _put_task "$2" "$3" "$4" ;;
  merge)      [ $# -eq 3 ] || _usage; _merge "$2" "$3" ;;
  write)      [ $# -eq 3 ] || _usage; _write "$2" "$3" ;;
  *)          _usage ;;
esac
