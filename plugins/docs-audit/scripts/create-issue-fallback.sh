#!/usr/bin/env bash
# create-issue-fallback.sh — gh CLI fallback for issue creation.
# Used by the audit prompt when the GitHub MCP server is unavailable.
# Usage: create-issue-fallback.sh <label> <title> <body-file>
# Prints the issue URL to stdout on success.
set -euo pipefail

LABEL="${1:?usage: create-issue-fallback.sh <label> <title> <body-file>}"
TITLE="${2:?...}"
BODY_FILE="${3:?...}"

gh issue create \
  --label "$LABEL" \
  --title "$TITLE" \
  --body-file "$BODY_FILE"
