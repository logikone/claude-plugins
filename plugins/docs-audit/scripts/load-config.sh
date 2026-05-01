#!/usr/bin/env bash
# load-config.sh — merge .docs-audit.json + .docs-audit.local.json with defaults
# Reads from current working directory (the consuming repo's root).
# Writes merged config as JSON to stdout. Exits non-zero on invalid JSON.
set -euo pipefail

DEFAULTS='{
  "label": "doc-audit",
  "loop_mode": "auto",
  "max_iterations": 10,
  "extra_audit_paths": [],
  "extra_operational_paths": [],
  "custom_linter": null
}'

SHARED="${SHARED_CONFIG:-.docs-audit.json}"
LOCAL="${LOCAL_CONFIG:-.docs-audit.local.json}"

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
