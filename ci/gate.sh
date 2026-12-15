#!/usr/bin/env bash
# ci/gate.sh — the checks to run before a commit or a push, in one command.
#
#   ci/gate.sh [--compat=auto|always|never] [--changed]
#
# --changed runs a partial gate for a quick check while you work. The validator runs
# only the test files of the plugins that the change touches, and the self-tests and
# mod checks run only when the change calls for them. A change under ci/ or .github/,
# or a tree outside git, runs everything. The structure checks, the skill lint, and the
# version check always run. The full gate stays the default, and CI runs everything.
#
# Stages, each timed. A failed stage does not stop the later ones.
#   validate   ci/validate-plugins.sh with the jq on PATH
#   compat     the same validator under jq 1.6, the oldest jq that the plugins support
#   selftests  every ci/test/*-test.sh, as the CI workflow runs them. One failing file
#              does not stop the others, and a new file runs without a change here.
#   mods       claude plugin validate and claude plugin test for each plugin whose
#              hooks/hooks.json names hook modules. Without the claude CLI, the stage
#              prints "NOT RUN" and does not fail, because CI has no claude CLI.
#   versions   ci/check-version-bumps.sh
#
# The compat stage doubles the run time, and it can only fail when a changed file
# holds jq code. --compat=auto, the default, runs it when a changed file ends in .sh
# or .jq. Test scripts count, because their jq filters run under the old jq too.
# Documents and manifests do not. The changed files are the uncommitted and
# untracked files, plus the commits that origin/main does not hold yet.
#
# JQ_COMPAT_DIR names a directory that holds a jq 1.6 binary named jq. Without it,
# auto prints "NOT RUN" for a pass that it needed, and does not fail. --compat=always
# without it exits 2, and so does a directory whose jq is not 1.6.
#
# GATE_CI_DIR overrides the directory that holds the stage scripts. The self-test
# uses it to run the gate against stubs.
#
# Exit codes: 0 every stage that ran passed, 1 a stage failed, 2 a usage error.
set -uo pipefail

GATE_CI_DIR="${GATE_CI_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
GATE_ROOT="$(cd "$GATE_CI_DIR/.." && pwd)"

# needs_compat: read file names on stdin. Succeed when one holds jq code. It reads
# the whole list and sends the output away. grep -q would stop at the first match,
# and the writer would then die of SIGPIPE, which pipefail reads as no match.
needs_compat() { grep -E '\.(sh|jq)$' >/dev/null; }

# changed_files: the files that this change touches. Outside a git repository the
# answer is unknown, so it names a script, and the compat pass runs.
changed_files() {
  if ! git -C "$GATE_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    echo "unknown.sh"
    return
  fi
  git -C "$GATE_ROOT" diff --name-only HEAD 2>/dev/null
  git -C "$GATE_ROOT" ls-files --others --exclude-standard 2>/dev/null
  if git -C "$GATE_ROOT" rev-parse --verify -q origin/main >/dev/null 2>&1; then
    git -C "$GATE_ROOT" diff --name-only origin/main...HEAD 2>/dev/null
  fi
}

# compat_dir_ok: succeed when JQ_COMPAT_DIR holds a jq 1.6.
compat_dir_ok() {
  local v
  v=$("$JQ_COMPAT_DIR/jq" --version 2>/dev/null) || return 1
  case "$v" in jq-1.6*) return 0 ;; *) return 1 ;; esac
}

# run_selftests: run every ci/test/*-test.sh in name order. The exit status is 1 when
# any file failed, and every file runs either way, so one run shows all the failures.
run_selftests() {
  local f rc=0
  for f in "$GATE_CI_DIR"/test/*-test.sh; do
    [ -f "$f" ] || continue
    echo "-- ${f#"$GATE_CI_DIR"/}"
    bash "$f" || rc=1
  done
  return "$rc"
}

# has_selftests: succeed when at least one ci/test/*-test.sh exists.
has_selftests() {
  local f
  for f in "$GATE_CI_DIR"/test/*-test.sh; do
    [ -f "$f" ] && return 0
  done
  return 1
}

# mod_plugins: print the directory of every plugin whose hooks/hooks.json names hook
# modules. A plugin without a modules key has no mod to check.
mod_plugins() {
  local f
  for f in "$GATE_ROOT"/plugins/*/hooks/hooks.json; do
    [ -f "$f" ] || continue
    if jq -e 'has("modules")' "$f" >/dev/null 2>&1; then
      dirname "$(dirname "$f")"
    fi
  done
}

# run_mods: validate and test each mod plugin with the claude CLI. The exit status is
# 1 when any check failed, and every plugin gets both checks either way.
run_mods() {
  local dir rc=0
  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    if [ -n "${CHANGED_PLUGINS+set}" ] && ! printf '%s\n' "$CHANGED_PLUGINS" | grep -qxF "$(basename "$dir")"; then
      continue
    fi
    echo "-- ${dir#"$GATE_ROOT"/}"
    claude plugin validate "$dir" || rc=1
    claude plugin test "$dir" || rc=1
  done < <(mod_plugins)
  return "$rc"
}

# changed_plugins: read changed file names on stdin. Print ALL when one is under ci/
# or .github/, otherwise the name of each plugin that a file is under.
changed_plugins() {
  awk -F/ '
    /^(ci|\.github)\// { all = 1 }
    $1 == "plugins" && NF > 2 { seen[$2] = 1 }
    END { if (all) print "ALL"; else for (p in seen) print p }
  ' | sort -u
}

# plugin_tests PLUGIN: print the validator label of each test file of the plugin. A
# plugin with hook scripts also gets the hook contract suite.
plugin_tests() {
  local p="$1" f
  for f in "$GATE_ROOT/plugins/$p"/scripts/tests/*-test.sh "$GATE_ROOT/plugins/$p"/hooks/scripts/tests/*-test.sh; do
    [ -f "$f" ] && echo "${f#"$GATE_ROOT/plugins/"}"
  done
  if [ -d "$GATE_ROOT/plugins/$p/hooks/scripts" ]; then echo "ci/hook-tests/run.sh"; fi
  return 0
}

usage() {
  echo "usage: ci/gate.sh [--compat=auto|always|never] [--changed]" >&2
  exit 2
}

# RESULTS holds one "name<TAB>status<TAB>seconds<TAB>note" for each stage. A stage
# that did not run has "-" for its seconds, because read treats a tab as white
# space and would merge two tabs in a row.
RESULTS=()
GATE_FAILED=0

# run_stage NAME COMMAND...: run the command, time it, and record the result.
run_stage() {
  local name="$1" start rc=0
  shift
  echo "== $name"
  start=$(date +%s)
  "$@" || rc=$?
  if [ "$rc" -eq 0 ]; then
    RESULTS+=("$name"$'\tPASS\t'"$(( $(date +%s) - start ))"$'\t')
  else
    RESULTS+=("$name"$'\tFAIL\t'"$(( $(date +%s) - start ))"$'\t')
    GATE_FAILED=1
  fi
}

# note_stage NAME STATUS NOTE: record a stage that did not run.
note_stage() { RESULTS+=("$1"$'\t'"$2"$'\t-\t'"$3"); }

print_summary() {
  local line name status secs note
  echo
  echo "Gate summary"
  for line in "${RESULTS[@]}"; do
    IFS=$'\t' read -r name status secs note <<<"$line"
    if [ "$secs" != "-" ]; then
      printf '  %-9s %-8s %5ss\n' "$name" "$status" "$secs"
    else
      printf '  %-9s %-8s  %s\n' "$name" "$status" "$note"
    fi
  done
}

main() {
  local mode=auto arg run_compat=no skip_note="" changed=no partial="" plugins p

  for arg in "$@"; do
    case "$arg" in
      --compat=auto|--compat=always|--compat=never) mode="${arg#--compat=}" ;;
      --changed) changed=yes ;;
      *) usage ;;
    esac
  done

  # Every guard runs before the first stage, so a usage error wastes no time.
  case "$mode" in
    never) skip_note="--compat=never" ;;
    always)
      if [ -z "${JQ_COMPAT_DIR:-}" ]; then
        echo "ci/gate.sh: --compat=always needs JQ_COMPAT_DIR, a directory that holds jq 1.6" >&2
        exit 2
      fi
      run_compat=yes
      ;;
    auto)
      if changed_files | needs_compat; then
        if [ -n "${JQ_COMPAT_DIR:-}" ]; then
          run_compat=yes
        else
          skip_note="NOT RUN, and a changed file holds jq code. Set JQ_COMPAT_DIR to a directory that holds jq 1.6, or pass --compat=never."
        fi
      else
        skip_note="no .sh or .jq file changed"
      fi
      ;;
  esac
  if [ "$run_compat" = yes ] && ! compat_dir_ok; then
    echo "ci/gate.sh: JQ_COMPAT_DIR must hold jq 1.6, and ${JQ_COMPAT_DIR}/jq is not jq 1.6" >&2
    exit 2
  fi

  # --changed: pick the test files from the changed plugins. CHANGED_PLUGINS, when set,
  # limits the mods stage too.
  if [ "$changed" = yes ] && git -C "$GATE_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    plugins=$(changed_files | changed_plugins)
    if [ "$plugins" != "ALL" ]; then
      CHANGED_PLUGINS="$plugins"
      VALIDATE_ONLY_FILE=$(mktemp)
      trap 'rm -f "$VALIDATE_ONLY_FILE"' EXIT
      for p in $plugins; do plugin_tests "$p"; done | sort -u > "$VALIDATE_ONLY_FILE"
      export VALIDATE_ONLY_FILE
      partial="PARTIAL: --changed ran the tests of: ${plugins:-no plugin}. CI runs every test."
      partial=$(printf '%s' "$partial" | tr '\n' ' ')
    fi
  fi

  run_stage validate bash "$GATE_CI_DIR/validate-plugins.sh"
  if [ "$run_compat" = yes ]; then
    run_stage compat env PATH="$JQ_COMPAT_DIR:$PATH" bash "$GATE_CI_DIR/validate-plugins.sh"
  elif [ "${skip_note#NOT RUN}" != "$skip_note" ]; then
    note_stage compat "NOT RUN" "${skip_note#NOT RUN, and }"
  else
    note_stage compat skipped "($skip_note)"
  fi
  if [ -n "$partial" ]; then
    note_stage selftests skipped "(--changed: no ci/ file changed)"
  elif has_selftests; then
    run_stage selftests run_selftests
  else
    note_stage selftests skipped "(no ci/test/*-test.sh)"
  fi
  if [ -z "$(mod_plugins)" ]; then
    note_stage mods skipped "(no plugin declares modules)"
  elif ! command -v claude >/dev/null 2>&1; then
    note_stage mods "NOT RUN" "claude is not on PATH, so the mod checks did not run. CI has no claude CLI."
  else
    run_stage mods run_mods
  fi
  run_stage versions bash "$GATE_CI_DIR/check-version-bumps.sh"

  print_summary
  if [ -n "$partial" ]; then echo; echo "$partial"; fi
  [ "$GATE_FAILED" -eq 0 ]
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
