#!/usr/bin/env bash
# iterate.sh — state machine for the docs-audit convergence loop.
# Subcommands: start | merge-findings | apply-fixes | count-findings
#              | summarize | check-convergence
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MATCH_DENYLIST="$SCRIPT_DIR/match-denylist.sh"

# shellcheck source=./repo-root.sh
. "$SCRIPT_DIR/repo-root.sh"

# State, findings paths, and the `git add` of fixed files are all repo-relative,
# so every subcommand runs from the repo root regardless of the caller's cwd.
cd "$(docs_audit_repo_root)"

cmd_start() {
  mkdir -p .docs-audit/state
  local existing
  # Pick the newest run dir (lex-largest by timestamp suffix). `ls -dt` orders by mtime.
  existing=$(ls -dt .docs-audit/state/run-* 2>/dev/null | head -1 || true)
  # Archive runs older than 24 hours so a crashed prior run doesn't pin every future
  # invocation to a stale directory.
  if [[ -n "$existing" ]] && [[ -f "$existing/run-meta.json" ]]; then
    local mtime
    # Try GNU stat first. GNU reads `-f` as "filesystem status", so `stat -f %m`
    # exits non-zero but still prints a multi-line report to stdout, and the
    # report would become the mtime. BSD stat rejects `-c`, prints nothing, and
    # falls through to its own `-f %m` form.
    mtime=$(stat -c %Y "$existing/run-meta.json" 2>/dev/null \
         || stat -f %m "$existing/run-meta.json" 2>/dev/null \
         || date +%s)
    local meta_age=$(( $(date +%s) - mtime ))
    if (( meta_age > 86400 )); then
      mkdir -p .docs-audit/state/archive
      mv "$existing" .docs-audit/state/archive/
      existing=""
    fi
  fi
  if [[ -z "$existing" ]] || [[ ! -f "$existing/run-meta.json" ]]; then
    local ts; ts=$(date -u +%Y-%m-%dT%H%M%S)
    local run_dir=".docs-audit/state/run-$ts"
    mkdir -p "$run_dir/iteration-1"
    local sha; sha=$(git rev-parse --short HEAD 2>/dev/null || echo "unknown")
    cat > "$run_dir/run-meta.json" <<JSON
{"start_time":"$ts","repo_sha":"$sha","converged_streak":0}
JSON
    # Absolute, because the caller `eval`s this in a shell that has not moved to
    # the repo root. A relative RUN_DIR would have the model's sub-agents writing
    # findings under the caller's cwd while the scripts read them from the root —
    # the loop would then converge on an empty findings set and `rm -rf` the wrong
    # directory. %q so a repo path containing spaces survives the eval.
    printf 'RUN_DIR=%q\n' "$PWD/$run_dir"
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
  printf 'RUN_DIR=%q\n' "$PWD/$existing"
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
  # Use `select(type=="object")` so a malformed line in findings.jsonl doesn't
  # crash the whole pipeline under `set -euo pipefail`.
  local categories
  categories=$(jq -r 'select(type=="object") | .category // empty' < "$findings" 2>/dev/null | sort -u || true)
  while IFS= read -r cat; do
    [[ -z "$cat" ]] && continue
    local applied_cat=0
    local applied_paths=()
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      # Skip non-JSON-object lines silently — they would otherwise abort jq.
      echo "$line" | jq -e 'type=="object"' >/dev/null 2>&1 || continue
      [[ "$(echo "$line" | jq -r '.category // empty')" == "$cat" ]] || continue
      local fix_class; fix_class=$(echo "$line" | jq -r '.fix_class // "flag-only"')
      [[ "$fix_class" == "auto" ]] || continue
      local path; path=$(echo "$line" | jq -r '.auto_fix.path')
      local op; op=$(echo "$line" | jq -r '.auto_fix.operation')
      local diff; diff=$(echo "$line" | jq -r '.auto_fix.diff')
      # Defense-in-depth gate: even if classified auto, refuse if path is operational.
      # Fail-closed: only treat exit 1 (explicit allow) as a green light. Any other
      # rc — including a crash of match-denylist.sh — is treated as deny.
      local match_rc=0
      bash "$MATCH_DENYLIST" "$path" >/dev/null 2>&1 || match_rc=$?
      case "$match_rc" in
        0) continue ;;  # explicitly denied
        1) : ;;          # explicitly allowed
        *)
          echo "WARN: match-denylist.sh crashed (rc=$match_rc) for path '$path' — refusing fix" >&2
          continue
          ;;
      esac
      case "$op" in
        append)
          printf '%s' "$diff" >> "$path"
          ;;
        create)
          mkdir -p "$(dirname "$path")"
          printf '%s' "$diff" > "$path"
          ;;
        edit)
          # diff is a unified diff; apply with patch -p0. `--no-backup-if-mismatch`
          # suppresses .orig files; `-r -` discards .rej rather than leaving them.
          echo "$diff" | patch --no-backup-if-mismatch -r - -p0 "$path" >/dev/null 2>&1 || continue
          ;;
        *)
          continue
          ;;
      esac
      applied=$((applied + 1))
      applied_cat=$((applied_cat + 1))
      applied_paths+=("$path")
    done < "$findings"
    if (( applied_cat > 0 )); then
      # Stage only the paths we actually fixed — never `git add -A`, which would
      # sweep up developer WIP and `.docs-audit/state/` runtime files.
      git add -- "${applied_paths[@]}"
      git diff --cached --quiet || git commit -q -m "chore(docs): freshness audit auto-fixes — $cat"
    fi
  done <<<"$categories"
  echo "$applied"
}

# Concatenating the per-category .jsonl files with `cat` fuses the last line of
# one file with the first line of the next whenever a sub-agent omits the trailing
# newline, silently destroying two findings. `awk 1` re-emits every record with a
# newline terminator, so the merge can't produce a malformed line.
cmd_merge_findings() {
  local run_dir="${1:?usage: merge-findings <run-dir> <iteration>}"
  local iter="${2:?usage: merge-findings <run-dir> <iteration>}"
  local dir="$run_dir/iteration-$iter"
  [[ -d "$dir" ]] || { echo "ERROR: missing $dir" >&2; return 1; }
  local out="$dir/findings.jsonl"
  local f
  : > "$out.tmp"
  for f in "$dir"/*.jsonl; do
    [[ -f "$f" ]] || continue
    [[ "$(basename "$f")" == "findings.jsonl" ]] && continue
    awk 1 "$f" >> "$out.tmp"
  done
  mv "$out.tmp" "$out"
  cmd_count_findings "$run_dir" "$iter"
}

# Counts well-formed findings, not lines: a blank line or a sub-agent's stray
# prose would inflate a `wc -l` count and stop the loop from ever converging.
cmd_count_findings() {
  local run_dir="${1:?usage: count-findings <run-dir> <iteration>}"
  local iter="${2:?usage: count-findings <run-dir> <iteration>}"
  local findings="$run_dir/iteration-$iter/findings.jsonl"
  if [[ ! -f "$findings" ]]; then
    echo 0
    return 0
  fi
  # Count line by line rather than with `jq -n '[inputs]'`: a single unparseable
  # line aborts the whole slurp, which would report zero findings for a file full
  # of them — and zero findings is the convergence signal.
  local count=0 line
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "${line//[[:space:]]/}" ]] && continue
    printf '%s' "$line" | jq -e 'type=="object"' >/dev/null 2>&1 && count=$((count + 1))
  done < "$findings"
  echo "$count"
}

cmd_summarize() {
  local run_dir="${1:?usage: summarize <run-dir> <iteration> <applied-count>}"
  local iter="${2:?usage: summarize <run-dir> <iteration> <applied-count>}"
  local applied="${3:?usage: summarize <run-dir> <iteration> <applied-count>}"
  if [[ ! "$applied" =~ ^[0-9]+$ ]]; then
    echo "ERROR: applied count '$applied' is not a number" >&2
    return 1
  fi
  local dir="$run_dir/iteration-$iter"
  [[ -d "$dir" ]] || { echo "ERROR: missing $dir" >&2; return 1; }
  local total; total=$(cmd_count_findings "$run_dir" "$iter")
  jq -n --argjson f "$total" --argjson a "$applied" \
    '{findings_count: $f, auto_fixed_count: $a}' > "$dir/summary.json.tmp"
  mv "$dir/summary.json.tmp" "$dir/summary.json"
  echo "$total"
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
  # `// 0` defaults missing/null streak to 0 so arithmetic doesn't trip `set -u`.
  local streak; streak=$(jq -r '.converged_streak // 0' "$meta")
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

case "${1:?usage: iterate.sh start|merge-findings|apply-fixes|count-findings|summarize|check-convergence}" in
  start) cmd_start ;;
  merge-findings) shift; cmd_merge_findings "$@" ;;
  apply-fixes) shift; cmd_apply_fixes "$@" ;;
  count-findings) shift; cmd_count_findings "$@" ;;
  summarize) shift; cmd_summarize "$@" ;;
  check-convergence) shift; cmd_check_convergence "$@" ;;
  *) echo "ERROR: unknown subcommand $1" >&2; exit 1 ;;
esac
