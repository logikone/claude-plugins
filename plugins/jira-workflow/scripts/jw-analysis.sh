#!/usr/bin/env bash
# Route an analysis batch, create a request ID, or validate a foreground reply.
# Usage:
#   jw-analysis.sh route OP --project P [--bytes N]
#   jw-analysis.sh request-id
#   jw-analysis.sh validate OP ID RESULT --allowed REFS [--evidence FILE]
set -u

helper="$(dirname "${BASH_SOURCE[0]}")/jw-analysis.mjs"
if [[ ${1:-} == route ]]; then
  # An unavailable runtime must leave the caller on its local path.
  if ! decision=$(node "$helper" "$@" 2>/dev/null) || [[ -z "$decision" ]]; then
    decision='{"route":"local","reason":"helper unavailable","line":"analysis route: local (helper unavailable)"}'
  fi
  printf '%s\n' "$decision"
else
  exec node "$helper" "$@"
fi
