---
status: accepted
---

# The mod is the only fetch path

The `jira-workflow` plugin is a Claude Code mod. Its `review_fetch` tool is the
only path that fetches the hierarchy review data. The tool calls the Jira
connector with `$.mcp.call`, saves each page to a file, and runs the tested
`jw-review.sh` commands through `$.process`. The `issue_types` tool and a guard
on `createJiraIssue` share the same module. The haiku fetcher agent is removed.

A model that relays Jira pages can drop a page and report a smaller result. The
tool cannot, because it saves the raw reply and `jw-review.sh check` compares
every count with the server count.

## Considered Options

- **Keep the agent as a fallback.** Rejected: it is a second path to test and
  keep in step with the first. The owner is the only user, and the owner runs a
  Claude Code that loads mods.
- **Port the fetch logic to TypeScript.** Rejected for now: the jq logic has its
  own tests, and the mod reuses it through `$.process`. A port would copy that
  logic and its tests, and it would put the two copies at risk of drift.
- **The mod as the only path (chosen).** The data is fetched by code, in a
  fixed order, with a bound on every loop.

## Consequences

The mod needs Claude Code 2.1.287 or later, in a terminal. The mod API is early
access and can change between releases.

`claude plugin test` cannot catch an engine error. The engine rejects a tool
result of the wrong shape and a `$` call that its scan does not list. It drops a
hook that outruns its 10 s budget. A live smoke run is part of each release:
`bash dev/jira-workflow/smoke-mod.sh PROJECT`.

An `ANTHROPIC_API_KEY` in the environment disables the claude.ai connectors. The
smoke script unsets it for each run.

A cloud routine cannot run the mod, so `jira-routine` no longer schedules the
hierarchy review. `jira-cron` schedules it in a session that loads the mod.

The mod acts only in a repository whose root holds `.jira-workflow.json`. The
guard fails open: a fault in the guard lets the call pass, so a defect in the
guard never blocks a user from Jira.
