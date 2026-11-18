#!/usr/bin/env bash
set -eu

printf '%s\n' "$*" >> "$STUB_DIR/calls"
[[ $# == 2 && $1 == status && $2 == --json ]]
n=0
if [[ -f $STUB_DIR/n ]]; then read -r n < "$STUB_DIR/n"; fi
n=$((n + 1))
echo "$n" > "$STUB_DIR/n"

if [[ -f $STUB_DIR/block ]]; then
  echo "$$" > "$STUB_DIR/blocked-pid"
  exec /bin/sleep 20
fi

# JSON fixtures omit optional fields to check the watcher's tab-separated rows.
a='{"id":"A","status":"running","kindLabel":"rescue","write":true,"summary":"implement"}'
b='{"id":"B","status":"running","kind":"review","summary":"line one\nline two\t0123456789012345678901234567890123456789012345678901234567890123456789"}'
x='{"id":"X","status":"running"}'
d=$(jq -cn '{id:"D",status:"running",phase:"review",updatedAt:((now-601)|todateiso8601)}')
c='{"id":"C","status":"completed","elapsed":"4s","summary":"quick"}'
case $n in
  1) printf '{"running":[%s],"recent":[{"id":"Z","status":"completed"}]}' "$a" ;;
  2) printf '{"running":[%s,%s,%s,%s]}' "$a" "$b" "$x" "$d" ;;
  3) printf '{"running":[%s],"recent":[%s,
       {"id":"A","status":"completed","elapsed":"3s","duration":"7s","summary":"implement"},
       {"id":"B","status":"failed","elapsed":"2s","summary":"review"},
       {"id":"X","status":"cancelled"}],"latestFinished":%s}' "$d" "$c" "$c" ;;
  4) printf '{"running":[%s]}' "$d" ;;
  6|7|8|9|10|11) exit 1 ;;
  *) printf '{"running":[%s],"recent":[%s]}' "$d" "$c" ;;
esac
