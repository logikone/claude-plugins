# jira-workflow: Multi-Project Support — Design

## Problem

`jira-workflow` assumes one Jira project per repo. `.jira-workflow.json` holds a
single `jira_project` string, and every skill, agent, and hook builds JQL filters
and issue-key regexes from that one value. Repos that track work across multiple
Jira projects (e.g. `WEB`, `API`, `MOBILE`) can't be served today.

## Goals

- Support N configured Jira projects per repo.
- Skills operating on an explicit issue key (`WEB-123`) infer the project from
  the key's prefix — no behavior change to how those skills are invoked.
- Skills that don't yet have a key (creating an issue, searching, grooming,
  sprint planning) resolve the target project from an explicit argument or a
  configured default.
- Cache correctness: transitions and the story-points field are scoped per
  project in real Jira (not just per issue type), so the cache must be too.
- Cache the Atlassian `cloud_id` once, since every MCP Atlassian call needs it.
- Migrate existing single-project configs without breaking them.

## Non-goals

- Per-project overrides of `agile_stance`, `points_scale`, or
  `sprint_auto_add`. These stay repo-wide, applying to all configured projects.
- Cross-project bulk operations (e.g. `jira-groom` auditing all configured
  projects in one run). Every scan targets exactly one project: the default,
  or one named explicitly.
- Supporting projects that live on different Atlassian cloud instances. One
  `cloud_id` per repo config, same assumption the plugin already makes
  implicitly today.

## Config schema (`.jira-workflow.json`)

```json
{
  "jira_projects": ["WEB", "API", "MOBILE"],
  "default_project": "WEB",
  "agile_stance": "pragmatic",
  "points_scale": "tshirt",
  "sprint_auto_add": false,
  "branch_excludes": ["main", "master"],
  "github_repo": "https://github.com/org/repo"
}
```

- `jira_projects` (required, array, min length 1): replaces the old
  `jira_project` (string).
- `default_project` (required, string): must be a member of `jira_projects`.
  Used whenever a skill needs a project and none was given explicitly.

### Migration

`jira-setup` reads the shared config; if it finds `jira_project` (old key)
without `jira_projects` (new key), it treats the file as legacy and offers to
migrate:

```
Found a single-project config (jira_project: "WEB").
Multi-project support needs jira_projects (a list) and default_project.

[1] Migrate now — jira_projects: ["WEB"], default_project: "WEB"
[2] Migrate and add more projects now
[3] Skip (keep using the legacy single-project field for now)
```

If [3], every skill and hook must still work exactly as today: treat
`jira_project` as an implicit single-entry `jira_projects` list. This keeps
existing repos working with zero forced action. [1]/[2] rewrite the file to
the new schema on save.

## Project resolution

**Skills with an explicit issue key** — `jira-transition`, `jira-done`,
`jira-pr`, `jira-quality`, `jira-comment`: unchanged. The project is the
key's prefix (`WEB-123` → `WEB`). No new argument, no config lookup needed
for project selection (still need `jira_projects`/cache lookups keyed by
that inferred project).

**Skills without a key yet** — `jira-create`, `jira-find`, `jira-groom`,
`jira-sprint`, `jira-sprint-plan`, `jira-sprint-review`: accept an optional
project-key argument. If omitted, use `default_project`. If a project is
named that isn't in `jira_projects`, reject with a clear error rather than
silently querying an unconfigured project. Each of these always targets
exactly one project per invocation — never "all configured projects".

## Cache schema (`.jira-workflow.cache.json`)

Re-keyed by project (fields and workflows are Jira-project-scoped, not just
issue-type-scoped — two projects can use different customfield IDs or
workflows even for identically-named issue types):

```json
{
  "cloud_id": "abc123-...",
  "transitions": {
    "WEB": {
      "Story": { "Backlog": { "In Progress": "11", "Done": "31" } }
    },
    "API": { "...": "..." }
  },
  "story_points_field": {
    "WEB": {
      "Story": {
        "field_id": "customfield_10016",
        "field_name": "Story Points",
        "type": "number"
      }
    }
  },
  "cached_at": "2026-08-17T..."
}
```

- `cloud_id`: discovered once via
  `mcp__claude_ai_Atlassian__getAccessibleAtlassianResources`, cached at the
  top level (not per-project — one Atlassian site assumed per repo config).
  Consumed by any skill/hook that needs it for a direct API call.
- `transitions` / `story_points_field`: same shape as today, with a new
  outer `<project>` key. Everything else (issue-type keying, `type: number`
  vs `type: option` + `values`, self-heal-on-miss behavior) is unchanged.

`jira-setup`'s seed pass (transitions sampling + story-points field
discovery) runs once per configured project instead of once per repo.

## Hooks

`load-config.sh` currently exports a single `JIRA_PROJECT`. It now exports:

- `JIRA_PROJECTS` — the full list (space-separated, matching how
  `JIRA_BRANCH_EXCLUDES` is already exported as a newline-separated list
  skills iterate with `while read`).
- `JIRA_DEFAULT_PROJECT` — the configured default.

`key_pattern` in `branch-detector.sh`, `commit-validator.sh`,
`context-monitor.sh`, and `session-start.sh` currently reads:

```bash
key_pattern="${JIRA_PROJECT}-[0-9]+"
```

It becomes an alternation built from the full project list:

```bash
key_pattern="($(echo "$JIRA_PROJECTS" | tr ' ' '|'))-[0-9]+"
# e.g. "(WEB|API|MOBILE)-[0-9]+"
```

So branch/commit detection matches any configured project's issue keys, not
just one. No other hook logic changes — `jw_branch_excluded` and the state-
file mechanics are untouched.

## Files touched

- `skills/jira-setup/SKILL.md` — new/updated: project-list config field
  (replacing single `jira_project`), legacy-config migration flow, per-
  project seed pass for the cache, per-project `cloud_id` discovery (once).
- `skills/jira-create/SKILL.md`, `jira-find/SKILL.md`, `jira-groom/SKILL.md`,
  `jira-sprint/SKILL.md`, `jira-sprint-plan/SKILL.md`,
  `jira-sprint-review/SKILL.md` — accept optional project argument, default
  to `default_project`, reject unconfigured projects.
- `skills/jira-transition/SKILL.md`, `jira-done/SKILL.md`, `jira-pr/SKILL.md`,
  `jira-quality/SKILL.md`, `jira-comment/SKILL.md` — resolve project from the
  issue key prefix for cache lookups (transitions, story-points field); no
  invocation-surface change.
- `agents/jira-context-analyzer.md`, `agents/jira-quality-checker.md` — build
  key-detection regexes from the full project list, not a single value.
- `hooks/scripts/load-config.sh`, `branch-detector.sh`,
  `commit-validator.sh`, `context-monitor.sh`, `session-start.sh` — as
  described above.
- `references/conventions.md`, `settings.example.md` — document the new
  config shape, migration behavior, and cache re-keying.

## Open questions / risks

- None blocking. The design intentionally keeps scope bounded (no per-
  project process-setting overrides, no cross-project bulk scans, no multi-
  cloud-instance support) per explicit YAGNI decisions made during
  brainstorming.
