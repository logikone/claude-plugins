#!/usr/bin/env bash
# Renders the fixed-shape announcement message from a registry entry, so
# the calling session doesn't retype the same template every cycle.
#
# Usage: compose-intro.sh <sentinel-id>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

id="${1:?usage: compose-intro.sh <sentinel-id>}"

entry=$(bash "$SCRIPT_DIR/registry.sh" get "$id")
[ -n "$entry" ] || { echo "compose-intro.sh: no registry entry for id $id" >&2; exit 1; }

session_ref=$(jq -r '.session_ref' <<< "$entry")
purpose=$(jq -r '.purpose' <<< "$entry")
scope=$(jq -r '.scope' <<< "$entry")

printf 'This session (%s) %s. Scope: %s. If you hit something matching that, relay it here and I'"'"'ll act on it.\n' \
  "$session_ref" "$purpose" "$scope"
