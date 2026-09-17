#!/usr/bin/env bash
# Renders the fixed-shape shutdown notice from a registry entry, so
# sentinel-stop doesn't retype the same template every time.
#
# Usage: compose-outro.sh <sentinel-id>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

id="${1:?usage: compose-outro.sh <sentinel-id>}"

entry=$(bash "$SCRIPT_DIR/registry.sh" get "$id")
[ -n "$entry" ] || { echo "compose-outro.sh: no registry entry for id $id" >&2; exit 1; }

session_ref=$(jq -r '.session_ref' <<< "$entry")
scope=$(jq -r '.scope' <<< "$entry")

printf 'This session (%s) is stopping and will no longer watch for hand-offs on: %s. Relay anything in that scope elsewhere, or start a new sentinel for it.\n' \
  "$session_ref" "$scope"
