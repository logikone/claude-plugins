#!/usr/bin/env bash
# Layer 1 — Structural Lint for Claude Code plugin skills and agents.
#
# Catches malformed SKILL.md/agent files, placeholder leaks, and broken
# cross-references before any LLM-based validation runs. See
# dev/jira-workflow/plans/01-structural-lint.md for the full rationale.
#
# Scope:
#   plugins/<plugin>/skills/<skill>/SKILL.md
#   plugins/<plugin>/agents/*.md
#   plugins/<plugin>/.claude-plugin/plugin.json
#   .claude-plugin/marketplace.json
#
# Out of scope: hook scripts (covered in Layer 6), references/*.md (docs).
#
# Output format: line-anchored, e.g.
#   plugins/foo/skills/bar/SKILL.md:42: description ends with workflow-summary sentence
#
# Design notes:
#   - PROJ-XXXX is the canonical generic ticket pattern in user-speech trigger
#     phrases ("start working on PROJ-XXXX"). It is allowed everywhere.
#   - MYPROJ, DEMO-, ${USER_PREFIX}, ${POINTS_SCALE}, <your-key>, <your-org> are
#     placeholder leaks if they appear outside ANY code span (fenced ``` or
#     inline `…`). Inline backticks are treated as protective even though the
#     plan says "fenced" — every existing skill uses inline backticks for
#     example values and flagging them all would be noise.
#   - Deferred-tool annotation: a skill that mentions a deferred-only tool
#     must also mention `ToolSearch` somewhere in the same file.
#   - Cross-reference check: only `references/X.md` path mentions are
#     verified. Skill-name-in-prose checks are left to a later layer because
#     of token-collision risk.
#
# Dependencies: jq, yq (mikefarah v4), grep, awk, sed.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

PLUGINS_DIR="${PLUGINS_DIR:-$REPO_ROOT/plugins}"
MARKETPLACE_JSON="${MARKETPLACE_JSON:-$REPO_ROOT/.claude-plugin/marketplace.json}"
DEFERRED_TOOLS_FILE="${DEFERRED_TOOLS_FILE:-$SCRIPT_DIR/deferred-tools.txt}"

# Canonical config keys. Used to flag near-miss typos like `branch_exclude`.
CONFIG_KEYS=(jira_projects default_project jira_project github_repo agile_stance points_scale require_epic_link
            issue_types projects sprint_auto_add branch_excludes user_prefix
            routine_environment_id routine_model hierarchy type_guide_dir)

require_jq

if ! command -v yq &>/dev/null; then
  echo "ERROR: yq (mikefarah v4) is required but not installed" >&2
  exit 1
fi

# Bare-prose placeholder leaks. PROJ-XXXX is intentionally absent.
# Order matters only for human readability of error messages.
PLACEHOLDERS=(
  'MYPROJ'
  'DEMO-[A-Z0-9]+'
  '\$\{USER_PREFIX\}'
  '\$\{POINTS_SCALE\}'
  '<your-key>'
  '<your-org>'
  '<your-repo>'
)

# Strip inline backtick spans and fenced code blocks, returning prose-only text.
# Each prose line keeps its original line number prefix so callers can grep
# placeholders and emit `path:line:` errors.
strip_code() {
  local file="$1"
  awk '
    BEGIN { in_fence = 0 }
    /^[[:space:]]*```/ { in_fence = !in_fence; print NR": "; next }
    {
      if (in_fence) { print NR": "; next }
      line = $0
      out = ""
      i = 1
      n = length(line)
      while (i <= n) {
        c = substr(line, i, 1)
        if (c == "`") {
          # find matching backtick
          j = i + 1
          while (j <= n && substr(line, j, 1) != "`") j++
          if (j <= n) { i = j + 1; continue }
          # unmatched — keep as-is
          out = out c; i++
          continue
        }
        out = out c
        i++
      }
      print NR": "out
    }
  ' "$file"
}

# Extract YAML frontmatter (between the two `---` markers) into stdout.
extract_frontmatter() {
  local file="$1"
  awk '
    BEGIN { count = 0 }
    /^---[[:space:]]*$/ { count++; if (count == 1) next; if (count == 2) exit }
    count == 1 { print }
  ' "$file"
}

read_description() {
  local file="$1"
  extract_frontmatter "$file" | yq -r '.description // ""' 2>/dev/null \
    | tr '\n' ' ' | sed 's/  */ /g; s/ $//'
}


# Returns 0 (true) if file is a SKILL.md, 1 otherwise. Agents have a different
# frontmatter convention (multi-line <example> blocks) so length and what-tail
# checks are skill-only.
is_skill_file() {
  [[ "$(basename "$1")" == "SKILL.md" ]]
}

# 1. Frontmatter shape
check_frontmatter() {
  local file="$1"
  local fm name desc dirname
  fm=$(extract_frontmatter "$file")
  if [[ -z "$fm" ]]; then
    fail "$file:1: no YAML frontmatter delimited by '---'"
    return 1
  fi
  # 1024-char limit applies to skills only; agents use long descriptions with
  # embedded <example> blocks per Anthropic agent conventions.
  if is_skill_file "$file" && [[ ${#fm} -gt 1024 ]]; then
    fail "$file:1: frontmatter is ${#fm} chars, exceeds 1024-char limit"
  fi
  name=$(echo "$fm" | yq -r '.name // ""' 2>/dev/null)
  desc=$(echo "$fm" | yq -r '.description // ""' 2>/dev/null)
  if [[ -z "$name" ]]; then
    fail "$file:1: missing required frontmatter key 'name'"
  fi
  if [[ -z "$desc" ]]; then
    fail "$file:1: missing required frontmatter key 'description'"
  fi
  if [[ -n "$name" ]] && ! [[ "$name" =~ ^[a-z0-9-]+$ ]]; then
    fail "$file:1: name '$name' must match [a-z0-9-]+"
  fi
  # SKILL.md: parent dir name == name. Agent: file basename (sans .md) == name.
  if [[ "$(basename "$file")" == "SKILL.md" ]]; then
    dirname=$(basename "$(dirname "$file")")
  else
    dirname="$(basename "$file" .md)"
  fi
  if [[ -n "$name" && "$name" != "$dirname" ]]; then
    fail "$file:1: name '$name' does not match container '$dirname'"
  fi
}

# 2. Description hygiene
check_description() {
  local file="$1"
  local desc
  desc=$(read_description "$file")
  [[ -z "$desc" ]] && return 0  # already flagged in check_frontmatter
  # Trigger lead-in: must start with one of the canonical phrases.
  case "$desc" in
    "Use when "*|"This skill should be used when "*|"Use this skill"*|"Use this agent"*) ;;
    *) fail "$file:1: description must start with 'Use when', 'This skill should be used when', 'Use this skill', or 'Use this agent'" ;;
  esac
  # What-tail heuristic applies to skills only. Agents commonly close with
  # workflow-summary <example> blocks that the heuristic isn't designed for.
  is_skill_file "$file" || return 0
  # Split into sentences, examine the last non-empty one. Flag if first word
  # is a verb other than {Use, Triggers, Activates, Also} AND the sentence
  # contains one of the workflow keywords.
  local last
  last=$(echo "$desc" | awk '
    {
      # split on .  ?  !  followed by space or end
      n = split($0, parts, /[.!?][[:space:]]+|[.!?]$/)
      for (i = n; i >= 1; i--) {
        s = parts[i]
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
        if (length(s) > 0) { print s; exit }
      }
    }
  ')
  if [[ -n "$last" ]]; then
    local first_word
    first_word=$(echo "$last" | awk '{print $1}')
    case "$first_word" in
      Use|Triggers|Activates|Also|It|""|*\"*|*\'*) ;;
      *)
        if echo "$last" | grep -Eqi '\b(then|before|after|produces|outputs|reviews|transitions)\b'; then
          fail "$file:1: description ends with workflow-summary sentence: '$last'"
        fi
        ;;
    esac
  fi
}

# 3. Placeholder hygiene
check_placeholders() {
  local file="$1"
  local prose
  prose=$(strip_code "$file")
  for pat in "${PLACEHOLDERS[@]}"; do
    while IFS= read -r match; do
      [[ -z "$match" ]] && continue
      local lineno="${match%%:*}"
      fail "$file:$lineno: placeholder leak in prose: $(echo "$match" | sed 's/^[0-9]*: //' | grep -oE "$pat" | head -1)"
    done < <(echo "$prose" | grep -nE "$pat" 2>/dev/null | sed 's/^[0-9]*://' )
  done
}

# 4. Cross-reference integrity (tier 1: references/X.md paths only)
check_cross_refs() {
  local file="$1"
  local plugin_root
  plugin_root="$(realpath "$file" | awk -F/skills/ '{print $1}' | awk -F/agents/ '{print $1}')"
  # If file is under plugins/X/agents/foo.md, plugin_root is plugins/X
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    local lineno="${line%%:*}"
    local content="${line#*:}"
    # Extract every references/<name>.md token
    while IFS= read -r ref; do
      [[ -z "$ref" ]] && continue
      local refpath="$plugin_root/$ref"
      if [[ ! -f "$refpath" ]]; then
        fail "$file:$lineno: missing referenced doc: $ref"
      fi
    done < <(echo "$content" | grep -oE 'references/[A-Za-z0-9_.-]+\.md' | sort -u)
  done < <(grep -nE 'references/[A-Za-z0-9_.-]+\.md' "$file" 2>/dev/null)
}

# 5. Tool annotations
check_tool_annot() {
  local file="$1"
  [[ -f "$DEFERRED_TOOLS_FILE" ]] || return 0
  # Skip if file contains a ToolSearch hint anywhere.
  if grep -q 'ToolSearch' "$file"; then
    return 0
  fi
  while IFS= read -r tool; do
    [[ -z "$tool" || "$tool" =~ ^# ]] && continue
    local hit
    hit=$(grep -n "\\b${tool}\\b" "$file" | head -1 || true)
    if [[ -n "$hit" ]]; then
      local lineno="${hit%%:*}"
      fail "$file:$lineno: mentions deferred tool '$tool' but no 'ToolSearch' annotation in file"
      return 1
    fi
  done < "$DEFERRED_TOOLS_FILE"
}

check_issue_brief() {
  local file="$1" diagnostic instruction
  if ! yq -e --front-matter=extract '."allowed-tools"[] | select(. == "mcp__jira-workflow__issue_brief")' "$file" >/dev/null 2>&1; then
    case "${file#"$PLUGINS_DIR/jira-workflow/skills/"}" in
      jira-start/SKILL.md|jira-quality/SKILL.md|jira-work/SKILL.md|jira-done/SKILL.md|jira-sprint/SKILL.md) fail "$file:1: allowed-tools must list mcp__jira-workflow__issue_brief" ;;
    esac
    return
  fi

  for instruction in 'Pass the `Raw:` path to a script. Never read the file into the conversation.' \
                     'do not retry through a raw `getJiraIssue`'; do
    if ! grep -Fq -- "$instruction" "$file"; then
      fail "$file:1: missing instruction: $instruction"
    fi
  done

  while IFS= read -r diagnostic; do
    fail "$file:$diagnostic"
  done < <(awk '
    { sub(/do not retry through a raw `getJiraIssue`/, ""); gsub(/`/, "") }
    /getJiraIssue/ && !/issue_brief is still missing after the ToolSearch load|\*all|^Tools to load:/ {
      print NR ": getJiraIssue requires a missing tool or a cold cache"
    }
    tolower($0) ~ /(^|[^[:alnum:]_])(cat|read)([^[:alnum:]_]|$).*raw([^[:alnum:]]|$)/ {
      print NR ": pass the Raw path to a script"
    }
  ' "$file")
}

# Skills that call Jira load the deferred tools in one ToolSearch call and read
# the cached cloud ID, so neither costs a failed call or a site lookup (issue 25).
check_jira_preload() {
  local file="$1"
  case "${file#"$PLUGINS_DIR/jira-workflow/skills/"}" in
    jira-start/SKILL.md|jira-done/SKILL.md|jira-create/SKILL.md|jira-pr/SKILL.md|jira-work/SKILL.md) ;;
    *) return 0 ;;
  esac
  grep -q 'ToolSearch' "$file" || fail "$file:1: load the deferred tools with ToolSearch before the first Jira call"
  grep -q 'cloud-id get' "$file" || fail "$file:1: read the cloud ID with jw-cache.sh cloud-id get"
}

# 6. Config-key consistency — flag near-miss typos
check_config_keys() {
  local file="$1"
  # Patterns that look like config-keys (snake_case identifiers) but aren't in
  # the canonical list. We grep for surrounding context (assignment, JSON key,
  # backtick) to avoid noise from prose words like 'agile' or 'scale'.
  local typos=(
    'branch_exclude\b'
    'agile_stance_value'
    'point_scale\b'
    'sprint_autoadd'
    'jira_project_key'
  )
  for pat in "${typos[@]}"; do
    while IFS= read -r hit; do
      [[ -z "$hit" ]] && continue
      local lineno="${hit%%:*}"
      fail "$file:$lineno: looks like a config-key typo (matches /$pat/) — canonical keys: ${CONFIG_KEYS[*]}"
    done < <(grep -nE "$pat" "$file" 2>/dev/null)
  done
}

# 7. Plugin manifest sanity — version sync between plugin.json and marketplace.json
check_version_sync() {
  [[ -f "$MARKETPLACE_JSON" ]] || { warn "marketplace.json not found at $MARKETPLACE_JSON; skipping version sync check"; return 0; }
  for plugin_dir in "$PLUGINS_DIR"/*/; do
    [[ -d "$plugin_dir" ]] || continue
    local manifest="$plugin_dir/.claude-plugin/plugin.json"
    [[ -f "$manifest" ]] || continue
    local plugin_name pv mv
    plugin_name=$(basename "$plugin_dir")
    pv=$(jq_get "$manifest" '.version')
    mv=$(jq -r --arg n "$plugin_name" '.plugins[] | select(.name == $n) | .version // empty' "$MARKETPLACE_JSON" 2>/dev/null)
    if [[ -z "$mv" ]]; then
      fail "$MARKETPLACE_JSON:1: plugin '$plugin_name' missing from marketplace.json"
    elif [[ -n "$pv" && "$pv" != "$mv" ]]; then
      fail "$manifest:1: version drift — plugin.json='$pv' marketplace.json='$mv'"
    fi
  done
}

main() {
  if [[ ! -d "$PLUGINS_DIR" ]]; then
    echo "No plugins directory at $PLUGINS_DIR" >&2
    exit 0
  fi

  local found=0
  # Skills
  while IFS= read -r skill; do
    found=1
    check_frontmatter  "$skill"
    check_description  "$skill"
    check_placeholders "$skill"
    check_cross_refs   "$skill"
    check_tool_annot   "$skill"
    check_issue_brief  "$skill"
    check_jira_preload "$skill"
    check_config_keys  "$skill"
  done < <(find "$PLUGINS_DIR" -path '*/skills/*/SKILL.md' -type f 2>/dev/null | sort)

  # Agents
  while IFS= read -r agent; do
    found=1
    check_frontmatter  "$agent"
    check_description  "$agent"
    check_placeholders "$agent"
    check_cross_refs   "$agent"
    check_tool_annot   "$agent"
    check_config_keys  "$agent"
  done < <(find "$PLUGINS_DIR" -path '*/agents/*.md' -type f 2>/dev/null | sort)

  check_version_sync

  if [[ $found -eq 0 ]]; then
    echo "No SKILL.md or agent files found under $PLUGINS_DIR" >&2
    exit 0
  fi

  if [[ $FAILED -eq 0 ]]; then
    pass "lint-skills: all checks passed"
    exit 0
  fi
  exit 1
}

main "$@"
