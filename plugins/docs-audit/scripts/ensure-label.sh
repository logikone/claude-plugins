#!/usr/bin/env bash
# ensure-label.sh — idempotent GitHub label creation via gh CLI.
# Usage: ensure-label.sh <label-name>
# (No MCP equivalent for label creation at time of writing; gh is required.)
set -euo pipefail

LABEL="${1:?usage: ensure-label.sh <label>}"

if gh label list --json name -q '.[].name' 2>/dev/null | grep -qx "$LABEL"; then
  exit 0
fi

gh label create "$LABEL" \
  --description "Output of docs-audit ralph-loop" \
  --color "BFD4F2"
