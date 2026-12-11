# claude-plugins

A personal Claude Code plugin marketplace. Each plugin has its own README with full setup and usage.

## Install

Add the marketplace, then install any plugin from it:

```
/plugin marketplace add logikone/claude-plugins
/plugin install <plugin-name>@logikone
```

## Plugins

| Plugin                                    | Summary                                                                      |
| ----------------------------------------- | ---------------------------------------------------------------------------- |
| [jira-workflow](plugins/jira-workflow/)   | Jira lifecycle management with Agile and Scrum quality gates                 |
| [deep](plugins/deep/)                     | Structured research on professions and topics                                |
| [docs-audit](plugins/docs-audit/)         | Convergence audit of a plugin marketplace's docs                             |
| [sentinel](plugins/sentinel/)             | Session watcher that announces itself to new sessions and takes hand-offs    |
| [codex-watch](plugins/codex-watch/)       | Session notifications for background Codex job events                        |

### jira-workflow

Manages the full Jira lifecycle from Claude Code and Codex. Skills cover issue discovery, quality
checks, sprint planning, state transitions, hierarchy alignment, and scrum master ceremonies. Every
write to Jira is a draft that you confirm first.
[Read the jira-workflow README](plugins/jira-workflow/README.md).

### deep

Researches a profession or a topic and saves the result as a persona, a blueprint, checklists, or a
report. It can also scaffold an agent, a skill, or a reference doc from a saved result.
[Read the deep README](plugins/deep/README.md).

### docs-audit

Audits the docs of a plugin marketplace repo until the findings stop changing. It fixes only
human-facing docs, flags operational files for review, and opens one GitHub issue for each run.
[Read the docs-audit README](plugins/docs-audit/README.md).

### sentinel

Turns a session into a named watcher. The sentinel tells each new session what to hand off to it, and
a start-up hook lists the active sentinels in every new session.
[Read the sentinel README](plugins/sentinel/README.md).

### codex-watch

Reports the start, end, failure, and stall of background Codex jobs in the current session.
[Read the codex-watch README](plugins/codex-watch/README.md).

## Add a plugin

1. Create `plugins/<plugin-name>/` with `.claude-plugin/plugin.json` and the plugin components.
2. Add a `README.md` to the plugin folder. It must hold the full documentation of the plugin.
3. Add an entry to `.claude-plugin/marketplace.json` with `"source": "./plugins/<plugin-name>"`.
4. Add the plugin to the table above, with a short summary and a link to its README.

Bump the plugin version with `ci/bump.sh <plugin> <patch|minor|major>` on every plugin change. See [AGENTS.md](AGENTS.md) for the full repo rules.
