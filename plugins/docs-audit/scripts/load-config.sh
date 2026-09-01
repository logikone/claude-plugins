#!/usr/bin/env bash
# load-config.sh — merge .docs-audit.json + .docs-audit.local.json with defaults
# Reads from the consuming repo's root, not the caller's working directory.
# Writes merged config as JSON to stdout. Exits non-zero on invalid JSON.
set -euo pipefail

# shellcheck source=./repo-root.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/repo-root.sh"

DEFAULTS='{
  "label": "doc-audit",
  "loop_mode": "auto",
  "max_iterations": 10,
  "extra_audit_paths": [],
  "extra_operational_paths": [],
  "custom_linter": null
}'

# Resolve the env overrides against the caller's cwd *before* moving to the repo
# root, so `SHARED_CONFIG=./fixture.json` keeps meaning what the caller meant.
SHARED="${SHARED_CONFIG:-}"
LOCAL="${LOCAL_CONFIG:-}"
[[ -n "$SHARED" && "$SHARED" != /* ]] && SHARED="$PWD/$SHARED"
[[ -n "$LOCAL" && "$LOCAL" != /* ]] && LOCAL="$PWD/$LOCAL"

cd "$(docs_audit_repo_root)"

SHARED="${SHARED:-.docs-audit.json}"
LOCAL="${LOCAL:-.docs-audit.local.json}"

shared_json='{}'
local_json='{}'

if [[ -f "$SHARED" ]]; then
  if ! shared_json=$(jq -ce 'if type == "object" then . else error("not an object") end' < "$SHARED" 2>/dev/null); then
    echo "ERROR: $SHARED is not a valid JSON object" >&2
    exit 1
  fi
fi

if [[ -f "$LOCAL" ]]; then
  if ! local_json=$(jq -ce 'if type == "object" then . else error("not an object") end' < "$LOCAL" 2>/dev/null); then
    echo "ERROR: $LOCAL is not a valid JSON object" >&2
    exit 1
  fi
fi

# Merge order: defaults <- shared <- local
# jq's `*` operator does deep merge for objects but replaces arrays/scalars,
# which matches our spec (local arrays replace shared arrays).
echo "$DEFAULTS" | jq --argjson s "$shared_json" --argjson l "$local_json" '. * $s * $l'
