#!/usr/bin/env bash
# Report the branch, Jira trailers and changed paths for jira-find.
set -euo pipefail
source "$(dirname "$0")/../hooks/scripts/load-config.sh"
git rev-parse --git-dir >/dev/null
branch=$(git branch --show-current)
base=$(jw_default_branch)
pattern=${1:-$(jw_key_pattern)}
branch_key=$(printf '%s\n' "$branch" | grep -oE -e "$pattern" | head -1 || true)
if git rev-parse --verify -q HEAD >/dev/null; then
  if [ "$base" = HEAD ]; then
    for local_base in main master; do
      if git show-ref --verify --quiet "refs/heads/$local_base"; then
        base=$local_base
        break
      fi
    done
  fi
  revisions=("$base..HEAD")
  if [ "$base" = HEAD ] || [ "${base#*/}" = "$branch" ]; then
    revisions=(-1 HEAD)
  fi
  trailers=$(git log "${revisions[@]}" --format='%(trailers:key=Jira-Issue,valueonly)' |
    { grep -oE -e "$pattern" || true; } | awk '!seen[$0]++')
  files=$(git diff --name-only -z HEAD | jq -Rs 'split("\u0000") | map(select(length > 0))')
else
  trailers=""
  files=$(git diff --cached --name-only -z | jq -Rs 'split("\u0000") | map(select(length > 0))')
fi
jq -n --arg branch "$branch" --arg key "$branch_key" --arg trailers "$trailers" --argjson files "$files" \
  '{branch:$branch, branch_key:(if $key=="" then null else $key end), commit_keys:($trailers|split("\n")|map(select(length>0))), modified_files:$files}'
