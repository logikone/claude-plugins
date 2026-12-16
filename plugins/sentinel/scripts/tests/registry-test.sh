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

by_name=$(bash "$REGISTRY_SH" get-by-name "plugins-v2" | jq -r '.id')
assert_eq "id-1" "$by_name" "get-by-name finds an entry by name"

by_name_miss=$(bash "$REGISTRY_SH" get-by-name "does-not-exist")
assert_eq "" "$by_name_miss" "get-by-name is empty for an unknown name"

update_out=$(bash "$REGISTRY_SH" update "id-1" --scope "a wider scope")
reannounce=$(jq -r '.reannounce' <<< "$update_out")
assert_eq "true" "$reannounce" "update signals reannounce when scope changes"
new_scope=$(jq -r '.entry.scope' <<< "$update_out")
assert_eq "a wider scope" "$new_scope" "update writes the new scope"
old_purpose=$(jq -r '.entry.purpose' <<< "$update_out")
assert_eq "fix plugins v2" "$old_purpose" "update leaves an unspecified field untouched"

noop_out=$(bash "$REGISTRY_SH" update "id-1" --scope "a wider scope")
noop_reannounce=$(jq -r '.reannounce' <<< "$noop_out")
assert_eq "false" "$noop_reannounce" "update signals no reannounce when nothing changed"

ref_out=$(bash "$REGISTRY_SH" update "id-1" --session-ref "new-session [zzz]")
ref_reannounce=$(jq -r '.reannounce' <<< "$ref_out")
assert_eq "true" "$ref_reannounce" "update signals reannounce when session_ref changes (resume case)"

rm -rf "$WORK"

# The uutils mkdir of Ubuntu 26.04 can exit 0 for both of two racing calls. A
# mkdir shim that always exits 0 for an existing directory stands in for it.
make_mkdir_shim() {
  mkdir "$WORK/bin"
  cat > "$WORK/bin/mkdir" <<'EOF'
#!/usr/bin/env bash
[ -d "${!#}" ] && exit 0
exec /bin/mkdir "$@"
EOF
  chmod +x "$WORK/bin/mkdir"
}

# A write must wait while a live process holds the lock, even when mkdir
# reports success.
new_root
make_mkdir_shim
sleep 30 & holder=$!
mkdir "$SENTINEL_REGISTRY.lock"; printf '%s' "$holder" > "$SENTINEL_REGISTRY.lock/pid"
PATH="$WORK/bin:$PATH" bash "$REGISTRY_SH" register "racer" "racer" "p" "s" "r" &
writer=$!
sleep 0.5
before=$(jq 'length' "$SENTINEL_REGISTRY")
rm -rf "$SENTINEL_REGISTRY.lock"
wait "$writer"
after=$(jq 'length' "$SENTINEL_REGISTRY")
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
assert_eq "0/1" "$before/$after" "a write waits for a live holder even when mkdir reports success"
rm -rf "$WORK"

# 16 parallel writers each keep their entry, also under the mkdir shim.
new_root
make_mkdir_shim
pids=()
for i in $(seq 1 16); do
  PATH="$WORK/bin:$PATH" bash "$REGISTRY_SH" register "id-$i" "n$i" "p" "s" "r" &
  pids+=("$!")
done
for p in "${pids[@]}"; do wait "$p"; done
assert_eq "16" "$(jq 'length' "$SENTINEL_REGISTRY")" "16 parallel writers each keep their entry"
assert_eq "0" "$([ -e "$SENTINEL_REGISTRY.lock" ] && echo 1 || echo 0)" "the last writer removes the lock"
rm -rf "$WORK"

# A lock whose holder died is reclaimed, so a crash does not block every write.
new_root
sleep 0 & dead=$!; wait "$dead"
mkdir "$SENTINEL_REGISTRY.lock"; printf '%s' "$dead" > "$SENTINEL_REGISTRY.lock/pid"
bash "$REGISTRY_SH" register "after-crash" "n" "p" "s" "r"
assert_eq "0/1" "$?/$(jq 'length' "$SENTINEL_REGISTRY")" "a write reclaims the lock of a dead holder"
rm -rf "$WORK"

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
