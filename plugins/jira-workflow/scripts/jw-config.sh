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
#   jw-config.sh get <key> [project]    Print one value (lists are newline-separated)
#   jw-config.sh points-scale <type> [project]
#                                       Print the scale for one issue type
#   jw-config.sh resolve-project [KEY]  Validate and print the target project
#   jw-config.sh key-pattern            Print a regex matching any project's key
#   jw-config.sh root                   Print the directory that holds the config
#   jw-config.sh hierarchy              Print the resolved hierarchy settings
#                                       (shared file only; defaults fill the gaps)
#   jw-config.sh codex-offload [project]
#                                       Print yes unless the local file opts out
#   jw-config.sh mirror                 Print the resolved mirror settings
#                                       (merged config, local wins by key; defaults
#                                       fill the gaps)
#
# The project argument is optional and trailing. It defaults to
# default_project. Note that jw-cache.sh takes the project first; these two
# tools have different contracts, and the order here keeps the earlier
# single-argument call sites working.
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
# Callers can rely on jira_projects always being a non-empty array. The first
# listed project is the default unless the config sets default_project. A
# default_project outside the list is a config error, and resolve-project
# reports it.
# Prints one config file's JSON, or {} when the file is absent. A file that is
# not exactly one JSON object stops the run with exit 2. A skill writes to
# Jira, so it must not guess a project from a config it cannot read. The hooks
# read the same file as {} instead, because a hook must never fail.
#
# The project and branch keys must also have their documented type. A string
# where a list belongs crashes jq with exit 5 and no hint of the key, and a
# number or list where a project key belongs would pick the wrong project. Each
# stops the run with exit 2 and names the file and the key. A null value counts
# as unset. A non-object projects or issue_types is not checked here: those two
# fall back to the defaults on purpose, and the tests pin that.
_read_config_file() {
  local file="$1" json problem
  [ -f "$file" ] || { printf '{}'; return 0; }
  json=$(jq -sec 'if length == 1 and (.[0] | type) == "object" then .[0] else empty end' \
    "$file" 2>/dev/null) || {
    echo "jw-config: $file is not a JSON object" >&2
    exit 2
  }
  problem=$(printf '%s' "$json" | jq -r '
    def strings: type == "array" and all(.[]; type == "string");
    [ (if .jira_projects != null and (.jira_projects | strings | not)
       then "jira_projects must be an array of strings" else empty end),
      (if .jira_project != null and (.jira_project | type) != "string"
       then "jira_project must be a string" else empty end),
      (if .default_project != null and (.default_project | type) != "string"
       then "default_project must be a string" else empty end),
      (if .branch_excludes != null and (.branch_excludes | strings | not)
       then "branch_excludes must be an array of strings" else empty end)
    ] | first // empty')
  if [ -n "$problem" ]; then
    echo "jw-config: $file: $problem" >&2
    exit 2
  fi
  printf '%s' "$json"
}

jw_merged_config() {
  local shared_json local_json
  shared_json=$(_read_config_file "$_shared")
  local_json=$(_read_config_file "$_local")

  jq -n --argjson s "$shared_json" --argjson l "$local_json" '
    # Full merge, local wins. branch_excludes is the one exception: it is
    # additive so a developer can exclude extra branches without dropping the
    # project list. This matches load-config.sh.
    # The local file never supplies hierarchy.*. Only the shared file does, so
    # the alignment check gives every teammate the same answer.
    # Only the local file supplies executable paths for the merge chain.
    (($s | del(.codex_offload, .watch_script, .merge_script)) * ($l | del(.hierarchy))) as $m
    | ($m.jira_projects // [] | map(select(. != null and . != ""))) as $explicit
    | (if ($explicit | length) > 0 then $explicit
       elif (($m.jira_project // "") | length) > 0 then [$m.jira_project]
       else ["MYPROJ"] end) as $projects
    | (if (($m.default_project // "") | length) > 0 then $m.default_project
       else $projects[0] end) as $default
    | $m
    + {
        jira_projects:   $projects,
        default_project: $default,
        agile_stance:    ($m.agile_stance // "pragmatic"),
        points_scale:    ($m.points_scale // "tshirt"),
        # Per-project settings. Always an object, so callers index it without
        # a null guard. `$s * $l` merges it one project at a time, so a local
        # file can override one project and leave the others in place.
        projects:        (if (($m.projects // {}) | type) == "object"
                          then ($m.projects // {}) else {} end),
        # Per-issue-type settings. Always an object so callers can index it
        # without a null guard. `$s * $l` merges this deeply, one type at a
        # time, so a local file that overrides a single issue type leaves the
        # rest of the shared map in place.
        issue_types:     (if (($m.issue_types // {}) | type) == "object"
                          then ($m.issue_types // {}) else {} end),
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

# jq text defining $scoped($p; $k): the value of key $k for project $p, or null.
#
# Two ladders exist. Only points_scale has a per-type dimension; the other
# three resolve projects[P][K], then the flat key, then the default.
#
# Only these four keys are project-scoped. Everything else stays flat:
# user_prefix is per developer, and jira_projects and default_project describe
# the set of projects rather than one member of it.
#
# Use `has` rather than `//` to test each level. `false // null` is null, so a
# `//` chain turns a configured require_epic_link: false into the flat true.
_JQ_SCOPED='
  def scoped($p; $k):
    if ($k | IN("agile_stance","points_scale","require_epic_link","sprint_auto_add"))
    then ((.projects[$p]? // null) as $entry
          | if (($entry | type) == "object") and ($entry | has($k))
            then $entry[$k] else null end)
    else null end;
'

# Defaults for the hierarchy settings. The alignment check reads the resolved
# block from the hierarchy subcommand and keeps no copy of these values.
_HIERARCHY_DEFAULTS='{
  "anchor_type": null,
  "required_sections": {
    "Strategic Initiative": ["purpose", "kpis", "out_of_scope", "decisions"],
    "Program": ["purpose", "kpis", "in_scope", "out_of_scope", "decisions"],
    "Project": ["purpose", "in_scope", "out_of_scope", "ends_when"],
    "Epic": ["purpose"],
    "*": ["purpose"]
  },
  "hard_signals": {
    "priorities": ["Highest", "High"],
    "types": ["Incident"],
    "due_soon_days": 7,
    "blocks_phrases": ["blocks"]
  },
  "priority_order": ["Highest", "High", "Medium", "Low", "Lowest"],
  "priority_unset": ["Medium"],
  "intake_types": ["Support", "Incident"],
  "review": {
    "catch_all_label": "catch-all",
    "catch_all_sections": ["purpose", "admission_test"],
    "catch_all_hints": ["improvement", "misc", "general", "one-off", "toil", "debt"],
    "stale_days": 90,
    "empty_grace_days": 14,
    "max_children_catch_all": 40,
    "report_issue": null,
    "max_age_days": {"Epic": 180, "Project": 365},
    "max_children": {"Epic": 20, "Project": 30}
  }
}'

# The section keys that hierarchy.required_sections may hold.
_HIERARCHY_SECTION_KEYS='["purpose","kpis","in_scope","out_of_scope","decisions","ends_when","admission_test"]'

# jq text for the hierarchy block. `user` is the shared file's block, or {} when
# it has none. A null value counts as unset, so strip_nulls drops it before the
# checks run. problems($keys) lists each fault, and the caller prints the first.
_JQ_HIERARCHY='
  def strs: type == "array" and all(.[]; type == "string");
  def nonneg: type == "number" and . >= 0 and . == floor;
  def strip_nulls:
    walk(if type == "object" then with_entries(select(.value != null)) else . end);
  def user: if .hierarchy == null then {} else .hierarchy end;
  def problems($keys):
    if type != "object" then ["hierarchy must be an object"]
    else
      [ (if has("anchor_type") and (.anchor_type | type) != "string"
         then "hierarchy.anchor_type must be a string" else empty end),
        (if has("required_sections") then
           (.required_sections
            | if type != "object"
              then "hierarchy.required_sections must be an object"
              else (to_entries[]
                    | if (.value | type) != "array"
                      then "hierarchy.required_sections.\(.key) must be an array of section keys"
                      else (.value[] as $k
                            | select(($k | IN($keys[])) | not)
                            | "hierarchy.required_sections.\(.key) has an unknown section key: \($k | tojson)")
                      end)
              end)
         else empty end),
        (if has("hard_signals") then
           (.hard_signals
            | if type != "object"
              then "hierarchy.hard_signals must be an object"
              else ((("priorities", "types", "blocks_phrases") as $f
                     | if has($f) and (.[$f] | strs | not)
                       then "hierarchy.hard_signals.\($f) must be an array of strings"
                       else empty end),
                    (if has("due_soon_days")
                        and ((.due_soon_days | type == "number" and . >= 0 and . == floor) | not)
                     then "hierarchy.hard_signals.due_soon_days must be a non-negative integer"
                     else empty end))
              end)
         else empty end),
        ((("priority_order", "priority_unset", "intake_types") as $f
          | if has($f) and (.[$f] | strs | not)
            then "hierarchy.\($f) must be an array of strings" else empty end)),
        (if has("review") then
           (.review
            | if type != "object"
              then "hierarchy.review must be an object"
              else ((if has("catch_all_label") and ((.catch_all_label | type == "string" and length > 0) | not)
                     then "hierarchy.review.catch_all_label must be a non-empty string" else empty end),
                    (if has("catch_all_sections") then
                       (if (.catch_all_sections | strs | not)
                        then "hierarchy.review.catch_all_sections must be an array of section keys"
                        else (.catch_all_sections[] as $k
                              | select(($k | IN($keys[])) | not)
                              | "hierarchy.review.catch_all_sections has an unknown section key: \($k | tojson)")
                        end)
                     else empty end),
                    (if has("catch_all_hints") and (.catch_all_hints | strs | not)
                     then "hierarchy.review.catch_all_hints must be an array of strings" else empty end),
                    (("stale_days", "empty_grace_days", "max_children_catch_all") as $f
                     | if has($f) and (.[$f] | nonneg | not)
                       then "hierarchy.review.\($f) must be a non-negative integer" else empty end),
                    (if has("report_issue") and (.report_issue | type) != "string"
                     then "hierarchy.review.report_issue must be a string" else empty end),
                    (("max_age_days", "max_children") as $f
                     | if has($f) then
                         (.[$f]
                          | if type != "object"
                            then "hierarchy.review.\($f) must be an object"
                            else (to_entries[]
                                  | select(.value | nonneg | not)
                                  | "hierarchy.review.\($f).\(.key) must be a non-negative integer")
                            end)
                       else empty end))
              end)
         else empty end)
      ]
    end;
'

# The mirror settings: how old a mirror may get before a tool syncs it, and the
# similarity thresholds. Each person owns a mirror, so the merged config supplies
# them and a local value wins by key. A null value counts as unset. An unknown key
# is ignored. problems lists each fault, and the caller prints the first.
_MIRROR_DEFAULTS='{"max_age_hours":12,"similar_threshold":0.6,"superseded_after_days":180,"superseded_threshold":0.45}'

_JQ_MIRROR='
  def pos: type == "number" and . > 0;
  def unit: type == "number" and . > 0 and . <= 1;
  def user: if .mirror == null then {} else .mirror end;
  def unset_nulls: if type == "object" then with_entries(select(.value != null)) else . end;
  def problems:
    if type != "object" then ["mirror must be an object"]
    else
      [ (("max_age_hours", "superseded_after_days") as $f
         | if has($f) and (.[$f] | pos | not)
           then "mirror.\($f) must be a number above 0" else empty end),
        (("similar_threshold", "superseded_threshold") as $f
         | if has($f) and (.[$f] | unit | not)
           then "mirror.\($f) must be a number above 0 and at most 1" else empty end) ]
    end;
'

_usage() {
  sed -n '/^# Usage:/,/^# Exit codes/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

case "${1:-}" in
  '')
    jw_merged_config
    ;;

  get)
    [ $# -ge 2 ] && [ $# -le 3 ] || _usage
    # Arrays print one element per line so callers can read them in a while
    # loop; scalars print bare. A missing or null value exits 1. The presence
    # check is a separate jq pass so a legitimately falsy value (for example
    # sprint_auto_add: false) is not mistaken for absence.
    merged=$(jw_merged_config)
    project="${3:-}"
    if [ -z "$project" ]; then
      project=$(printf '%s' "$merged" | jq -r '.default_project')
    fi
    if ! printf '%s' "$merged" | jq -e "$_JQ_SCOPED"'
      (scoped($p; $k) != null) or (has($k) and (.[$k] != null))
    ' --arg k "$2" --arg p "$project" >/dev/null; then
      echo "jw-config: no value for key '$2'" >&2
      exit 1
    fi
    printf '%s' "$merged" | jq -r "$_JQ_SCOPED"'
      (scoped($p; $k)) as $s
      | (if $s != null then $s else .[$k] end) as $v
      | if ($v | type) == "array" then ($v | map(tostring) | join("\n"))
        else ($v | tostring) end
    ' --arg k "$2" --arg p "$project"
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
    [ $# -ge 2 ] && [ $# -le 3 ] || _usage
    merged=$(jw_merged_config)
    project="${3:-}"
    if [ -z "$project" ]; then
      project=$(printf '%s' "$merged" | jq -r '.default_project')
    fi
    # Most specific wins. A project that does not estimate says so about every
    # type it holds, so a project-wide scale outranks a cross-project default
    # for one type name: projects.API.points_scale "none" beats
    # issue_types.Story "fibonacci" for API/Story.
    printf '%s' "$merged" | jq -r --arg t "$2" --arg p "$project" '
      def scale($o): if ($o | type) == "object"
                     then (($o[$t]? // null)
                           | if type == "object" then .points_scale else null end)
                     else null end;
      (.projects[$p]? // null) as $proj
      | (if ($proj | type) == "object" then $proj else {} end) as $proj
      | [ scale($proj.issue_types),
          ($proj.points_scale // null),
          scale(.issue_types),
          .points_scale ]
      | map(select(. != null))
      | first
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

  root)
    # The directory the config files live in. Callers that read or write a
    # config file ask for it here rather than running `git rev-parse
    # --show-toplevel` themselves. A linked worktree resolves to the main
    # checkout when the config sits there, and only this script knows that.
    printf '%s\n' "$_root"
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

  hierarchy)
    # The alignment check's settings. Only the shared file supplies them, so
    # every teammate gets the same answer. A user value replaces a default key
    # by key: jq `*` merges objects and replaces arrays, so a listed
    # required_sections type replaces its own default whole.
    #
    # A local hierarchy key has no effect. Say so once on stderr, because a
    # developer who sets one expects it to apply. An unreadable local file is
    # not this command's concern, so the probe stays silent about it.
    [ $# -eq 1 ] || _usage
    shared_json=$(_read_config_file "$_shared")
    if [ -f "$_local" ] && jq -e 'type == "object" and has("hierarchy")' "$_local" >/dev/null 2>&1; then
      echo "jw-config: ${_local##*/}: hierarchy is ignored; set it in ${_shared##*/}" >&2
    fi
    problem=$(printf '%s' "$shared_json" | jq -r --argjson keys "$_HIERARCHY_SECTION_KEYS" \
      "$_JQ_HIERARCHY"'
      user | strip_nulls | problems($keys) | first // empty')
    if [ -n "$problem" ]; then
      echo "jw-config: ${_shared}: $problem" >&2
      exit 2
    fi
    printf '%s' "$shared_json" | jq -S -c --argjson defaults "$_HIERARCHY_DEFAULTS" \
      "$_JQ_HIERARCHY"'
      $defaults * (user | strip_nulls)
      | .hard_signals.due_soon_days |= floor
      | .review |= (.stale_days |= floor
                    | .empty_grace_days |= floor
                    | .max_children_catch_all |= floor
                    | .max_age_days |= map_values(floor)
                    | .max_children |= map_values(floor))'
    ;;

  codex-offload)
    [ $# -le 2 ] || _usage
    merged=$(jw_merged_config)
    problem=$(printf '%s' "$merged" | jq -r '
      .codex_offload
      | if . == null then empty
        elif type != "object" then "codex_offload must be an object"
        elif has("enabled") and (.enabled | type != "boolean")
        then "codex_offload.enabled must be a boolean"
        elif has("disabled") and (.disabled | type != "array" or any(.[]; type != "string"))
        then "codex_offload.disabled must be an array of strings"
        else empty end')
    if [ -n "$problem" ]; then
      echo "jw-config: ${_local}: $problem" >&2
      exit 2
    fi
    printf '%s' "$merged" | jq -r --arg project "${2:-}" '
      (if $project == "" then .default_project else $project end) as $p
      | .codex_offload
      | if .enabled == false or ((.disabled // []) | index($p)) != null then "no" else "yes" end'
    ;;

  mirror)
    [ $# -eq 1 ] || _usage
    # Check each file on its own, so that an error names the file that holds the fault.
    # jw_merged_config has already stopped the run for a file that is not an object.
    for file in "$_shared" "$_local"; do
      problem=$(_read_config_file "$file" | jq -r "$_JQ_MIRROR"'
        user | unset_nulls | problems | first // empty')
      if [ -n "$problem" ]; then
        echo "jw-config: ${file}: $problem" >&2
        exit 2
      fi
    done
    jw_merged_config | jq -S -c --argjson defaults "$_MIRROR_DEFAULTS" "$_JQ_MIRROR"'
      $defaults * (user | unset_nulls)
      | {max_age_hours, similar_threshold, superseded_after_days, superseded_threshold}'
    ;;

  *)
    _usage
    ;;
esac
