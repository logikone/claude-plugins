#!/usr/bin/env bash
# gh-stub.sh — recorded fake `gh` for tests.
# Behavior controlled by env vars:
#   GH_STUB_LABEL_LIST: newline-separated label names that "exist"
#   GH_STUB_LABEL_CREATE_FAIL: if "1", `gh label create` exits 1
#   GH_STUB_RECORD: file path to append recorded invocations to
set -euo pipefail

if [[ -n "${GH_STUB_RECORD:-}" ]]; then
  printf 'gh %s\n' "$*" >> "$GH_STUB_RECORD"
fi

case "$1 ${2:-}" in
  "label list")
    # Output the existing labels per env var, JSON if --json is requested.
    # If `-q <expr>` is also passed, run the JSON through jq with that expr
    # (real gh applies the -q expression to the JSON output).
    if [[ " $* " == *" --json name "* ]]; then
      _json="$(printf '%s\n' "${GH_STUB_LABEL_LIST:-}" | jq -R 'select(length>0) | {name: .}' | jq -s .)"
      # Look for -q <expr> in the args
      _q_expr=""
      _prev=""
      for _arg in "$@"; do
        if [[ "$_prev" == "-q" ]]; then
          _q_expr="$_arg"
          break
        fi
        _prev="$_arg"
      done
      if [[ -n "$_q_expr" ]]; then
        printf '%s\n' "$_json" | jq -r "$_q_expr"
      else
        printf '%s\n' "$_json"
      fi
    else
      printf '%s\n' "${GH_STUB_LABEL_LIST:-}"
    fi
    ;;
  "label create")
    if [[ "${GH_STUB_LABEL_CREATE_FAIL:-0}" == "1" ]]; then
      echo "label create failed" >&2
      exit 1
    fi
    exit 0
    ;;
  "issue create")
    echo "https://github.com/example/repo/issues/123"
    exit 0
    ;;
  *)
    echo "gh-stub: unhandled args: $*" >&2
    exit 99
    ;;
esac
