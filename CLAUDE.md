# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

A personal Claude Code plugin marketplace. The root of the repo acts as a marketplace that Claude Code can point at to
discover and install plugins. Each plugin lives in `plugins/<plugin-name>/`.

## Repo structure

```
.claude-plugin/marketplace.json  # Marketplace registry — what Claude Code reads when this repo is installed as a marketplace
plugins/
  <plugin-name>/
    .claude-plugin/plugin.json   # Plugin manifest (name, version, description, author)
    agents/                      # Agent definitions (.md files)
    hooks/
      hooks.json                 # Hook declarations referencing scripts via $CLAUDE_PLUGIN_ROOT
      scripts/                   # Shell scripts executed by hooks
    scripts/                     # Shell helpers invoked by skills (not hooks)
      tests/                     # Unit tests, run by ci/validate-plugins.sh
    skills/                      # Slash commands (<skill-name>/SKILL.md)
    references/                  # Reference documents loaded by skills/agents
    *.example.json               # Shared config template (to be copied to project root)
    *.local.example.json         # Per-developer config template
    settings.example.md          # Configuration documentation
    README.md
```

## Adding a new plugin

1. Create `plugins/<plugin-name>/` with `.claude-plugin/plugin.json`
2. Add components: `agents/`, `hooks/hooks.json`, `skills/`, `references/`, example config files
3. Add an entry to `.claude-plugin/marketplace.json` with `"source": "./plugins/<plugin-name>"`
4. Keep the `version` in `marketplace.json` in sync whenever `plugin.json` is bumped

## Plugin manifest schema

`plugin.json` fields (based on existing plugins and official marketplace schema):

```json
{
  "name": "plugin-name",
  "version": "0.1.0",
  "description": "...",
  "author": {
    "name": "...",
    "email": "..."
  },
  "keywords": [
    "..."
  ]
}
```

## jira-workflow plugin

The only current plugin. It provides Jira lifecycle management via agents, hooks, and references.

**Configuration** (placed in the *consuming* project's root, not this repo):

- `.jira-workflow.json` — shared, committed: sets `jira_project`, `agile_stance`, `points_scale`, `sprint_auto_add`,
  `branch_excludes`
- `.jira-workflow.local.json` — per-developer, gitignored: `user_prefix` sets branch naming prefix; can also
  override `agile_stance`, `points_scale`, and `sprint_auto_add` (honored by skills, not by hooks — see below)

**Hook behavior**: hooks fire on `SessionStart` (initial context injection), `PostToolUse:Bash` (commit trailer
validation, branch detection), and `UserPromptSubmit` (ambient context monitor). Hooks use `$CLAUDE_PLUGIN_ROOT`
to locate their scripts. Hooks only honor `user_prefix` and `branch_excludes` from the local config — project-wide
settings (`agile_stance`, `points_scale`, `sprint_auto_add`, `jira_project`) are always read from the shared file
so team-wide quality gates stay consistent. Skills perform a full merge and honor all local overrides.

**Two config readers, on purpose**: `hooks/scripts/load-config.sh` implements the hook semantics above (shared file
wins for project-wide settings); `scripts/jw-config.sh` implements the skill semantics (full merge, local wins).
Skills call `jw-config.sh` and `scripts/jw-cache.sh` rather than reading `.jira-workflow*.json` directly — see
`plugins/jira-workflow/references/helper-scripts.md`. Any skill calling them needs `Bash` in its `allowed-tools`.

**`agile_stance` values**: `textbook` (blocks on DoR/DoD gaps), `pragmatic` (warns only, default), `structural` (
format-only enforcement).
