#!/usr/bin/env bash
# iterate.sh — state machine for the docs-audit convergence loop.
# Subcommands: start | apply-fixes | check-convergence
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MATCH_DENYLIST="$SCRIPT_DIR/match-denylist.sh"

cmd_start() {
  mkdir -p .docs-audit/state
  local existing
  existing=$(ls -d .docs-audit/state/run-* 2>/dev/null | head -1 || true)
  if [[ -z "$existing" ]] || [[ ! -f "$existing/run-meta.json" ]]; then
    local ts; ts=$(date -u +%Y-%m-%dT%H%M%S)
    local run_dir=".docs-audit/state/run-$ts"
    mkdir -p "$run_dir/iteration-1"
    local sha; sha=$(git rev-parse --short HEAD 2>/dev/null || echo "unknown")
    cat > "$run_dir/run-meta.json" <<JSON
{"start_time":"$ts","repo_sha":"$sha","converged_streak":0}
JSON
    echo "RUN_DIR=$run_dir"
    echo "ITERATION=1"
    return 0
  fi
  # Determine next iteration: highest existing iteration-N with summary.json + 1
  local last=0
  for d in "$existing"/iteration-*; do
    [[ -f "$d/summary.json" ]] || continue
    local n="${d##*iteration-}"
    (( n > last )) && last=$n
  done
  local next=$((last + 1))
  mkdir -p "$existing/iteration-$next"
  echo "RUN_DIR=$existing"
  echo "ITERATION=$next"
}

cmd_apply_fixes() {
  local run_dir="${1:?usage: apply-fixes <run-dir> <iteration>}"
  local iter="${2:?usage: apply-fixes <run-dir> <iteration>}"
  local findings="$run_dir/iteration-$iter/findings.jsonl"
  if [[ ! -f "$findings" ]]; then
    echo 0
    return 0
  fi
  local applied=0
  # Process category-by-category so each category gets its own commit.
  local categories
  categories=$(jq -r '.category' < "$findings" 2>/dev/null | sort -u)
  for cat in $categories; do
    local applied_cat=0
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      [[ "$(echo "$line" | jq -r '.category')" == "$cat" ]] || continue
      local fix_class; fix_class=$(echo "$line" | jq -r '.fix_class // "flag-only"')
      [[ "$fix_class" == "auto" ]] || continue
      local path; path=$(echo "$line" | jq -r '.auto_fix.path')
      local op; op=$(echo "$line" | jq -r '.auto_fix.operation')
      local diff; diff=$(echo "$line" | jq -r '.auto_fix.diff')
      # Defense-in-depth gate: even if classified auto, refuse if path is operational
      if bash "$MATCH_DENYLIST" "$path" >/dev/null 2>&1; then
        continue
      fi
      case "$op" in
        append)
          printf '%s' "$diff" >> "$path"
          ;;
        create)
          mkdir -p "$(dirname "$path")"
          printf '%s' "$diff" > "$path"
          ;;
        edit)
          # diff is a unified diff; apply with patch -p0
          echo "$diff" | patch -p0 "$path" >/dev/null 2>&1 || continue
          ;;
        *)
          continue
          ;;
      esac
      applied=$((applied + 1))
      applied_cat=$((applied_cat + 1))
    done < "$findings"
    if (( applied_cat > 0 )); then
      git add -A
      git diff --cached --quiet || git commit -q -m "chore(docs): freshness audit auto-fixes — $cat"
    fi
  done
  echo "$applied"
}

cmd_check_convergence() {
  local run_dir="${1:?usage: check-convergence <run-dir> <iteration> <max>}"
  local iter="${2:?...}"
  local max="${3:?...}"
  local summary="$run_dir/iteration-$iter/summary.json"
  if [[ ! -f "$summary" ]]; then
    echo "ERROR: missing $summary" >&2
    return 1
  fi
  local f; f=$(jq -r '.findings_count' "$summary")
  local a; a=$(jq -r '.auto_fixed_count' "$summary")
  local meta="$run_dir/run-meta.json"
  local streak; streak=$(jq -r '.converged_streak' "$meta")
  if [[ "$f" == "0" && "$a" == "0" ]]; then
    streak=$((streak + 1))
  else
    streak=0
  fi
  jq --argjson s "$streak" '.converged_streak = $s' "$meta" > "$meta.tmp" && mv "$meta.tmp" "$meta"
  if (( streak >= 2 )); then
    echo "DONE"
  elif (( iter >= max )); then
    echo "TIMEOUT"
  else
    echo "CONTINUE"
  fi
}

case "${1:?usage: iterate.sh start|apply-fixes|check-convergence}" in
  start) cmd_start ;;
  apply-fixes) shift; cmd_apply_fixes "$@" ;;
  check-convergence) shift; cmd_check_convergence "$@" ;;
  *) echo "ERROR: unknown subcommand $1" >&2; exit 1 ;;
esac
