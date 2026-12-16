#!/bin/bash
# Store the last completed merge-chain step for one issue.
set -uo pipefail
export LC_ALL=C
umask 077

fail() {
  printf 'JW-CHAIN FAILED: %s\n' "$1"
  exit 2
}

steps=(kickoff spec spec-approved build review pr watch merge-approved merged "done")
step_index() {
  local i
  for i in "${!steps[@]}"; do
    if [[ ${steps[i]} == "$1" ]]; then
      echo "$i"
      return 0
    fi
  done
  return 1
}

action=${1:-}
key=${2:-}
[[ $key =~ ^[A-Z][A-Z0-9_]*-[0-9]+$ ]] || fail "expected an issue key"
pr=null
branch=''
case $action in
  get|clear) [[ $# == 2 ]] || fail "$action takes one key" ;;
  set)
    step=${3:-}
    next=$(step_index "$step") || fail "unknown step: $step"
    shift 3
    while (( $# )); do
      case $1 in
        --pr)
          [[ ${2:-} =~ ^[1-9][0-9]*$ ]] || fail "expected a positive PR number"
          pr=$2 ;;
        --branch)
          [[ -n ${2:-} && $2 != -* ]] || fail "expected a branch name"
          branch=$2 ;;
        *) fail "unknown option: $1" ;;
      esac
      shift 2
    done ;;
  *) fail "expected get, set, or clear" ;;
esac

dir=${JW_CHAIN_DIR:-}
if [[ -z $dir ]]; then
  [[ -n ${XDG_STATE_HOME:-} || -n ${HOME:-} ]] || fail "no state directory"
  dir=${XDG_STATE_HOME:-$HOME/.local/state}/jira-workflow/chain
fi
file="$dir/$key.json"
if [[ $action == set ]]; then
  mkdir -p -- "$dir" || fail "cannot create $dir"
elif [[ ! -e $dir && ! -L $dir ]]; then
  [[ $action == get ]] && exit 1
  exit 0
fi
[[ -d $dir && -x $dir ]] || fail "cannot access $dir"

# Serialize the read and the replacement so two writers cannot move the step backwards.
if [[ $action != get ]]; then
  lock="$file.lock"
  tmp=''
  # mkdir alone is not exclusive: the uutils mkdir of Ubuntu 26.04 can exit 0
  # for two racing calls. The run that creates the pid file with O_EXCL
  # (noclobber) holds the lock.
  mkdir -- "$lock" 2>/dev/null || fail "cannot lock $lock"
  if ! ( set -C; printf '%s' "$$" > "$lock/pid" ) 2>/dev/null; then
    # Remove a directory that no run claimed, so that it does not block later runs.
    [[ -e $lock/pid ]] || rmdir -- "$lock" 2>/dev/null
    fail "cannot lock $lock"
  fi
  cleanup() {
    if [[ -n $tmp ]]; then rm -f -- "$tmp"; fi
    rm -f -- "$lock/pid"
    rmdir -- "$lock"
  }
  trap cleanup EXIT
  trap 'fail "interrupted"' HUP INT TERM
fi

if [[ $action == clear ]]; then
  rm -f -- "$file" || fail "cannot clear $file"
  exit 0
fi

state='{}'
if [[ -e $file || -L $file ]]; then
  [[ -f $file ]] || fail "invalid state file: $file"
  state=$(jq -cse --arg key "$key" '
    select(length == 1) | .[0] | select(.key == $key
      and (.step | type == "string") and (.updated | type == "string")
      and has("pr") and (.pr == null or (.pr | type == "number" and . > 0 and . == floor))
      and has("branch") and (.branch == null or (.branch | type == "string")))
  ' < "$file") || fail "cannot read state from $file"
  current=$(jq -r '.step' <<< "$state") || fail "cannot read the saved step"
  index=$(step_index "$current") || fail "unknown saved step: $current"
  if [[ $action == get ]]; then
    printf '%s\n' "$state"
    exit 0
  fi
  (( next >= index )) || fail "cannot move from $current to $step"
elif [[ $action == get ]]; then
  exit 1
fi

tmp=$(mktemp "$file.XXXXXX") || fail "cannot create a temporary file in $dir"
jq -ce --arg key "$key" --arg step "$step" --argjson pr "$pr" --arg branch "$branch" '
  {key: $key, step: $step, pr: ($pr // .pr),
   branch: (if $branch == "" then .branch else $branch end), updated: (now | todateiso8601)}
' <<< "$state" > "$tmp" || fail "cannot write the checkpoint"
mv -f -- "$tmp" "$file" || fail "cannot replace $file"
