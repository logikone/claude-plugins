#!/usr/bin/env bash
# repo-root.sh — resolve the consuming repo's root. Meant to be sourced.
#
# Every docs-audit script is relative-path-based: config files, .docs-audit/state,
# and the repo-relative paths inside findings.jsonl that get `git add`ed. Anchoring
# all of them to the repo root means a skill invoked from a subdirectory behaves
# the same as one invoked from the root, instead of silently reading no config and
# writing state in the wrong place.

docs_audit_repo_root() {
  if [[ -n "${CLAUDE_PROJECT_DIR:-}" && -d "${CLAUDE_PROJECT_DIR}" ]]; then
    printf '%s\n' "$CLAUDE_PROJECT_DIR"
    return 0
  fi
  local git_root
  if git_root=$(git rev-parse --show-toplevel 2>/dev/null) && [[ -n "$git_root" ]]; then
    printf '%s\n' "$git_root"
    return 0
  fi
  pwd
}
