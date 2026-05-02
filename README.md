# claude-plugins

A personal Claude Code plugin marketplace.

## Install the full marketplace

Point Claude Code at this repo's root:

```
source: "https://github.com/logikone/claude-plugins"
```

## Install a single plugin

Point Claude Code at the plugin's subdirectory:

| Plugin | Path |
|--------|------|
| jira-workflow | `plugins/jira-workflow/` |

## Add a new plugin

1. Create `plugins/<plugin-name>/` with `.claude-plugin/plugin.json` and components
2. Add an entry to `.claude-plugin/marketplace.json`

<!-- additional plugin entries -->
- `docs-audit` — `plugins/docs-audit/` — Ralph-loop convergence audit of marketplace docs; flags drift / coverage / consistency issues and auto-fixes human-facing supporting docs.