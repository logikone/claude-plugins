#!/usr/bin/env bash
# Unit tests for scripts/registry.sh — the shared sentinel registry.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REGISTRY_SH="$(cd "$SCRIPT_DIR/.." && pwd)/registry.sh"

PASS=0
FAIL=0
WORK=""

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

new_root() {
  WORK=$(mktemp -d)
  export SENTINEL_REGISTRY_DIR="$WORK"
  export SENTINEL_REGISTRY="$WORK/registry.json"
}

new_root
bash "$REGISTRY_SH" register "id-1" "plugins" "fix plugins" "claude-plugins only" "claude-plugins [abc]"
count=$(jq 'length' "$SENTINEL_REGISTRY")
assert_eq "1" "$count" "register adds one entry"

name=$(jq -r '.[0].name' "$SENTINEL_REGISTRY")
assert_eq "plugins" "$name" "registered name is stored"

bash "$REGISTRY_SH" register "id-2" "other" "other purpose" "other scope" "other [def]"
count=$(jq 'length' "$SENTINEL_REGISTRY")
assert_eq "2" "$count" "second register adds a second entry"

# Re-registering the same id replaces rather than duplicates.
bash "$REGISTRY_SH" register "id-1" "plugins-v2" "fix plugins v2" "claude-plugins only" "claude-plugins [abc]"
count=$(jq 'length' "$SENTINEL_REGISTRY")
assert_eq "2" "$count" "re-register with same id does not duplicate"
name=$(jq -r --arg id "id-1" '.[] | select(.id == $id) | .name' "$SENTINEL_REGISTRY")
assert_eq "plugins-v2" "$name" "re-register updates fields"

before=$(jq -r --arg id "id-1" '.[] | select(.id == $id) | .last_seen' "$SENTINEL_REGISTRY")
sleep 1
bash "$REGISTRY_SH" touch "id-1"
after=$(jq -r --arg id "id-1" '.[] | select(.id == $id) | .last_seen' "$SENTINEL_REGISTRY")
if [[ "$after" > "$before" ]]; then
  echo "PASS: touch bumps last_seen"; ((PASS++)) || true
else
  echo "FAIL: touch did not bump last_seen ($before -> $after)"; ((FAIL++)) || true
fi

bash "$REGISTRY_SH" deregister "id-2"
count=$(jq 'length' "$SENTINEL_REGISTRY")
assert_eq "1" "$count" "deregister removes the entry"

rm -rf "$WORK"

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
