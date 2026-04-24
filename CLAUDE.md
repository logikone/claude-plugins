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
    references/                  # Reference documents loaded by skills/agents
    *.example.json               # Shared config template (to be copied to project root)
    *.local.example.json         # Per-developer config template
    settings.example.md          # Configuration documentation
    README.md
```

## Adding a new plugin

1. Create `plugins/<plugin-name>/` with `.claude-plugin/plugin.json`
2. Add components: `agents/`, `hooks/hooks.json`, `references/`, example config files
3. Add an entry to `.claude-plugin/marketplace.json` with `"source": "./plugins/<plugin-name>"`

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
- `.jira-workflow.local.json` — per-developer, gitignored: overrides any shared key; `user_prefix` sets branch naming
  prefix

**Hook behavior**: hooks fire on `PostToolUse:Bash` (commit trailer validation, branch detection) and
`UserPromptSubmit` (ambient Jira context monitor). Hooks use `$CLAUDE_PLUGIN_ROOT` to locate their scripts.

**`agile_stance` values**: `textbook` (blocks on DoR/DoD gaps), `pragmatic` (warns only, default), `structural` (
format-only enforcement).
