#!/bin/bash
# deep-workflow.sh — run manifests for the deep:deep-workflow orchestrator.
#
# A manifest records one research run: its subject, its classification, the
# component it is meant to produce, and every research artifact planned for it.
# It lives at <output_dir>/.deep-workflow/<slug>.json and is the authority on
# the run — deep-workflow invokes its sub-skills through the Skill tool, which
# returns no value, so the run is re-read from disk rather than remembered.
#
# Run state is deliberately NOT part of deep-artifact.sh: that script is about
# artifacts, and every skill in the plugin sources it.
#
# Exit codes:
#   0  success
#   1  manifest not found, or `next` found no pending artifact
#   2  bad arguments, invalid JSON input, or unknown subcommand
#   3  `init` against a manifest whose run is still in_progress
#
# jq filters are single-quoted on purpose: $id, $st and friends are jq
# variables bound with --arg, not shell expansions.
# shellcheck disable=SC2016

# shellcheck source=./deep-config.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/deep-config.sh"

set -euo pipefail

_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

_wf_dir() { printf '%s\n' "$(deep_output_dir)/.deep-workflow"; }

_wf_path() { printf '%s\n' "$(_wf_dir)/$1.json"; }

# Atomic write: never leave a half-written manifest behind on interrupt.
_atomic_write() {
  local target="$1" content="$2" tmp
  mkdir -p "$(dirname "$target")"
  tmp=$(mktemp "${target}.XXXXXX")
  printf '%s\n' "$content" > "$tmp"
  mv "$tmp" "$target"
}

# Print the manifest, or exit 1. A corrupt manifest is a miss: there is
# nothing safe to resume from either way.
_wf_read() {
  local file
  file=$(_wf_path "$1")
  [ -f "$file" ] || exit 1
  jq -e '.' "$file" 2>/dev/null || exit 1
}

_require_object() {
  if ! printf '%s' "$1" | jq -e 'type == "object"' >/dev/null 2>&1; then
    echo "deep-workflow: expected a JSON object" >&2
    exit 2
  fi
}

# What an artifact is, as a jq predicate. The skill is the usual writer and
# always sends the full shape, but a manifest is hand-editable by design —
# `init` refuses to clobber a run in flight precisely so a human can go and
# look — so the shape is checked rather than assumed. An artifact with no slug
# reaches the pre-gate as `deep-artifact.sh path report null`, which asks the
# user to research nothing.
_ARTIFACT_PREDICATE='
def bad_artifact:
  ((.kind // "") != "profession" and (.kind // "") != "report")
  or (((.subject // "") | tostring) == "")
  or (((.slug // "") | tostring) == "")
  or ((.status // "pending") as $s
      | $s != "pending" and $s != "done" and $s != "skipped");
'

# Fill in the two fields with exactly one sensible starting value, so a caller
# never has to send them.
_ARTIFACT_DEFAULTS='.status = (.status // "pending") | .path = (.path // null)'

# Validate one artifact and print it with defaults applied.
_normalize_artifact() {
  local json="$1"
  _require_object "$json"
  if printf '%s' "$json" | jq -e "$_ARTIFACT_PREDICATE bad_artifact" >/dev/null; then
    echo "deep-workflow: invalid artifact — needs kind (profession|report), subject, slug; status must be pending, done, or skipped" >&2
    exit 2
  fi
  printf '%s' "$json" | jq -c "$_ARTIFACT_DEFAULTS"
}

# Validate every artifact in a manifest and print it with defaults applied.
_normalize_manifest() {
  local json="$1" count bad
  # Count first, then name. An artifact with no `id` and an empty `subject`
  # labels as "" — jq's `//` passes an empty string through — so a check on the
  # joined string would let exactly the worst entry go by.
  count=$(printf '%s' "$json" | jq "$_ARTIFACT_PREDICATE"'
    [.artifacts[]? | select(bad_artifact)] | length')
  if [ "$count" -gt 0 ]; then
    bad=$(printf '%s' "$json" | jq -r "$_ARTIFACT_PREDICATE"'
      [.artifacts[]? | select(bad_artifact)
       | if ((.id // "") | tostring) != "" then .id
         elif ((.subject // "") | tostring) != "" then .subject
         else "(unnamed)" end] | join(", ")')
    echo "deep-workflow: $count invalid artifact(s) in manifest: $bad — each needs kind (profession|report), subject, slug" >&2
    exit 2
  fi
  printf '%s' "$json" | jq -c '.artifacts = [.artifacts[]? | '"$_ARTIFACT_DEFAULTS"']'
}

# init refuses only when a run is still in flight — that is the one case where
# overwriting loses work. A completed predecessor is archived under its own
# created_at so the slug stays the stable name for the current run.
_init() {
  local slug="$1" json="$2" file normalized
  _require_object "$json"
  # Validate before touching disk: a rejected plan must not archive a
  # predecessor. `|| exit 2` because _normalize_manifest's own exit fires in
  # the command substitution's subshell — without it a rejected plan would
  # write an empty manifest.
  normalized=$(_normalize_manifest "$json") || exit 2
  file=$(_wf_path "$slug")

  if [ -f "$file" ]; then
    local status stamp archive
    # A corrupt manifest must not read as in_progress: `read` exits 1 on it,
    # so the skill would offer a fresh run, land back here, and exit 3 forever.
    if ! jq -e '.' "$file" >/dev/null 2>&1; then
      echo "deep-workflow: manifest at '$file' is not valid JSON — move it aside" >&2
      exit 2
    fi
    status=$(jq -r '.status // "in_progress"' "$file")
    if [ "$status" != "complete" ]; then
      echo "deep-workflow: run '$slug' is still in progress — resume it or complete it" >&2
      exit 3
    fi
    stamp=$(jq -r '.created_at // ""' "$file" | tr -cd '[:alnum:]')
    if [ -z "$stamp" ]; then stamp=$(_now | tr -cd '[:alnum:]'); fi
    archive="$(_wf_dir)/$slug.$stamp.json"
    if [ -e "$archive" ]; then
      echo "deep-workflow: archive '$archive' already exists — move it aside" >&2
      exit 2
    fi
    mv "$file" "$archive"
  fi

  _atomic_write "$file" "$(printf '%s' "$normalized" | jq '.')"
}

_usage() {
  cat >&2 <<'EOF'
usage: deep-workflow.sh <command> [args]
  path <slug>                     print the manifest path
  init <slug> <manifest-json>     write a new run; exit 3 if one is in progress
  read <slug>                     print the manifest; exit 1 if absent
EOF
  exit 2
}

case "${1:-}" in
  path)  [ $# -eq 2 ] || _usage; _wf_path "$2" ;;
  init)  [ $# -eq 3 ] || _usage; _init "$2" "$3" ;;
  read)  [ $# -eq 2 ] || _usage; _wf_read "$2" ;;
  *)     _usage ;;
esac
