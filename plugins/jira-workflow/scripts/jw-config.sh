#!/bin/bash
# Skill-facing config resolver for the jira-workflow plugin.
#
# Skills and hooks read the same two files but with different merge rules:
#
#   hooks/scripts/load-config.sh  Project-wide settings come from the shared
#                                 file only, so a developer's local file cannot
#                                 weaken a team-wide quality gate.
#   this script                   Full merge, local wins — skills honor every
#                                 local override.
#
# Keep those semantics separate. This script sources load-config.sh for
# _jw_find_root and jw_key_pattern only; it never calls _jw_load and never
# reads the JIRA_* variables that _jw_load exports.
#
# Usage:
#   jw-config.sh                        Print the merged config as JSON
#   jw-config.sh get <key>              Print one value (lists are newline-separated)
#   jw-config.sh points-scale <type>    Print the scale for one issue type
#   jw-config.sh resolve-project [KEY]  Validate and print the target project
#   jw-config.sh key-pattern            Print a regex matching any project's key
#
# Exit codes: 0 ok, 1 unknown key or missing value, 2 usage or validation error.

# Sourced before `set -e` on purpose: load-config.sh uses `[ -f x ] && y`
# guards that return non-zero when the file is absent, which would abort an
# errexit shell.
# shellcheck source=../hooks/scripts/load-config.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../hooks/scripts" && pwd)/load-config.sh"

set -euo pipefail

_root=$(_jw_find_root)
_shared="$_root/.jira-workflow.json"
_local="$_root/.jira-workflow.local.json"

# Emits the merged config with the legacy single-project schema normalized away.
# Callers can rely on jira_projects always being a non-empty array and
# default_project always being a member of it.
jw_merged_config() {
  local shared_json="{}" local_json="{}"
  if [ -f "$_shared" ]; then shared_json=$(cat "$_shared"); fi
  if [ -f "$_local" ]; then local_json=$(cat "$_local"); fi

  jq -n --argjson s "$shared_json" --argjson l "$local_json" '
    # Full merge, local wins. branch_excludes is the one exception: it is
    # additive so a developer can exclude extra branches without dropping the
    # project list. This matches load-config.sh.
    ($s * $l) as $m
    | ($m.jira_projects // [] | map(select(. != null and . != ""))) as $explicit
    | (if ($explicit | length) > 0 then $explicit
       elif (($m.jira_project // "") | length) > 0 then [$m.jira_project]
       else ["MYPROJ"] end) as $projects
    | (if (($m.default_project // "") | length) > 0 then $m.default_project
       elif (($m.jira_project // "") | length) > 0 then $m.jira_project
       else $projects[0] end) as $default
    | $m
    + {
        jira_projects:   $projects,
        default_project: $default,
        agile_stance:    ($m.agile_stance // "pragmatic"),
        points_scale:    ($m.points_scale // "tshirt"),
        # Per-issue-type settings. Always an object so callers can index it
        # without a null guard. `$s * $l` merges this deeply, one type at a
        # time, so a local file that overrides a single issue type leaves the
        # rest of the shared map in place.
        issue_types:     ($m.issue_types // {}),
        # Check for null explicitly. A `// true` default turns a
        # configured false into true.
        require_epic_link: (if ($m.require_epic_link == null) then true
                            else $m.require_epic_link end),
        sprint_auto_add: ($m.sprint_auto_add // false),
        user_prefix:     ($m.user_prefix // ""),
        github_repo:     ($m.github_repo // ""),
        branch_excludes: ((($s.branch_excludes // ["main","master"]) + ($l.branch_excludes // [])) | unique)
      }
    | del(.jira_project)
  '
}

_usage() {
  sed -n '/^# Usage:/,/^# Exit codes/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

case "${1:-}" in
  '')
    jw_merged_config
    ;;

  get)
    [ $# -eq 2 ] || _usage
    # Arrays print one element per line so callers can read them in a while
    # loop; scalars print bare. A missing or null value exits 1. The presence
    # check is a separate jq pass so a legitimately falsy value (for example
    # sprint_auto_add: false) is not mistaken for absence.
    merged=$(jw_merged_config)
    if ! printf '%s' "$merged" | jq -e --arg k "$2" 'has($k) and (.[$k] != null)' >/dev/null; then
      echo "jw-config: no value for key '$2'" >&2
      exit 1
    fi
    printf '%s' "$merged" | jq -r --arg k "$2" '
      .[$k] as $v
      | if ($v | type) == "array" then ($v | map(tostring) | join("\n"))
        else ($v | tostring) end
    '
    ;;

  points-scale)
    # The scale for one issue type. The type's own setting wins. Otherwise use
    # the project-wide points_scale, which jw_merged_config defaults to tshirt.
    #
    # Test the per-type value against null instead of using `//`. A per-type
    # "none" turns estimation off for that type, and `//` must not swallow it.
    #
    # An entry that is not an object reads as no override. A config can hold
    # the shorthand form {"Story": "fibonacci"}, and indexing a string in jq
    # is a hard error that would abort the calling skill.
    #
    # An unknown issue type is not an error. It is the common case, and it
    # means "use the default", so this always exits 0.
    [ $# -eq 2 ] || _usage
    jw_merged_config | jq -r --arg t "$2" '
      (.issue_types[$t]
       | if type == "object" then .points_scale else null end) as $per_type
      | if $per_type == null then .points_scale else $per_type end
    '
    ;;

  resolve-project)
    # Explicit argument wins, then default_project. Rejects any project the
    # config does not list — that guard is required by every skill that
    # accepts a project-key argument.
    merged=$(jw_merged_config)
    requested="${2:-}"
    if [ -z "$requested" ]; then
      requested=$(printf '%s' "$merged" | jq -r '.default_project')
    fi
    if ! printf '%s' "$merged" | jq -e --arg p "$requested" '.jira_projects | index($p)' >/dev/null; then
      configured=$(printf '%s' "$merged" | jq -r '.jira_projects | join(", ")')
      echo "jw-config: project '$requested' is not configured (jira_projects: $configured)" >&2
      exit 2
    fi
    printf '%s\n' "$requested"
    ;;

  key-pattern)
    # jw_key_pattern reads JIRA_PROJECTS, which _jw_load populates from the
    # shared file only. Skills need the merged list, so set it here from the
    # merged config rather than relying on the sourced value.
    # shellcheck disable=SC2034  # read by jw_key_pattern from load-config.sh
    JIRA_PROJECTS=$(jw_merged_config | jq -r '.jira_projects | join(" ")')
    # jw_key_pattern omits the trailing newline because hooks interpolate it
    # mid-string. Add one here so shell capture and terminal use both behave.
    printf '%s\n' "$(jw_key_pattern)"
    ;;

  *)
    _usage
    ;;
esac
