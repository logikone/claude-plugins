# Marketplace Restructure Design

**Date:** 2026-04-24
**Status:** Approved

## Goal

Convert the `jira-workflow` repo into a multi-plugin marketplace (`claude-plugins`)
that can host additional Claude Code plugins in the future while keeping each
plugin individually installable.

## Directory Layout

```
~/Source-Personal/claude-plugins/        ← repo root (moved + renamed)
├── README.md                            ← marketplace overview and install instructions
├── marketplace.json                     ← umbrella index listing all plugins
└── plugins/
    └── jira-workflow/                   ← plugin content (moved from repo root)
        ├── .claude-plugin/
        │   └── plugin.json              ← sufficient for standalone install
        ├── agents/
        ├── hooks/
        │   ├── hooks.json
        │   └── scripts/
        ├── skills/
        ├── references/
        ├── jira-workflow.example.json
        ├── jira-workflow.local.example.json
        └── settings.example.md
```

## Key Decisions

**One `marketplace.json` at the root only.** Each plugin's `.claude-plugin/plugin.json`
is sufficient for individual installation. A per-plugin `marketplace.json` would be
redundant.

**`plugins/` subdirectory over flat root-level directories.** Keeps the root clean as
more plugins are added, leaves room for `docs/` and a top-level README, and makes the
marketplace/plugin boundary explicit.

**No shared infrastructure layer.** Plugins are fully self-contained. A shared layer
would break individual installability (cross-directory relative paths fail outside the
monorepo context). Revisit only if a second plugin is added with genuine overlap.

## Changes Required

### 1. Move directory on disk

```bash
mkdir -p ~/Source-Personal
mv ~/Source/jira-workflow ~/Source-Personal/claude-plugins
```

### 2. Move plugin content into `plugins/jira-workflow/`

Inside the repo, move all plugin content from root into `plugins/jira-workflow/`:

```
agents/          → plugins/jira-workflow/agents/
hooks/           → plugins/jira-workflow/hooks/
skills/          → plugins/jira-workflow/skills/
references/      → plugins/jira-workflow/references/
.claude-plugin/  → plugins/jira-workflow/.claude-plugin/
docs/            → plugins/jira-workflow/docs/
*.json           → plugins/jira-workflow/  (jira-workflow.example.json etc.)
settings.example.md → plugins/jira-workflow/settings.example.md
```

The root retains only `marketplace.json` and `README.md`.

### 3. Update root `marketplace.json`

```json
{
  "name": "claude-plugins",
  "owner": {
    "name": "logikone",
    "email": "4296009+logikone@users.noreply.github.com"
  },
  "plugins": [
    {
      "name": "jira-workflow",
      "source": "./plugins/jira-workflow",
      "description": "Full Jira lifecycle management with Agile/Scrum best practices.",
      "version": "0.1.0"
    }
  ]
}
```

### 4. Audit internal path references

Hook scripts use `$CLAUDE_PLUGIN_ROOT` which resolves to the plugin directory at
runtime — no changes needed. Verify no hardcoded absolute paths referencing
`~/Source/jira-workflow` exist in hook command strings.

## Adding Future Plugins

1. Create `plugins/<plugin-name>/` with `.claude-plugin/plugin.json` and components
2. Add an entry to the root `marketplace.json`

No other coordination required between plugins.

## Out of Scope

- GitHub remote setup (no remote exists yet)
- Changes to any skill, agent, hook, or reference content
- Shared infrastructure between plugins
