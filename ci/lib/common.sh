#!/usr/bin/env bash
# Shared output helpers for CI scripts. Source this file; do not execute directly.

FAILED=0
RED='\033[0;31m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
NC='\033[0m'

pass() { echo -e "${GREEN}✓${NC} $*"; }
warn() { echo -e "${YELLOW}⚠${NC} $*"; }
fail() { echo -e "${RED}✗${NC} $*" >&2; FAILED=$((FAILED+1)); }

require_jq() {
  if ! command -v jq &>/dev/null; then
    echo "ERROR: jq is required but not installed" >&2
    exit 1
  fi
}

# Returns empty string on any error (missing file, bad JSON, absent key). Validate JSON before calling.
jq_get() {
  local file="$1" filter="$2"
  jq -r "$filter // empty" "$file" 2>/dev/null
}
