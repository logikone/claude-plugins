# Jira Workflow Plugin — Configuration

jira-workflow uses three JSON files at your **project root** (the directory
where you run Claude Code): two you configure, one it generates.

| File                        | Purpose                                                | Committed?      |
| --------------------------- | ------------------------------------------------------ | --------------- |
| `.jira-workflow.json`       | Shared project settings                                | Yes             |
| `.jira-workflow.local.json` | Per-developer overrides                                | No (gitignored) |
| `.jira-workflow.cache.json` | Cached Jira metadata (transitions, story-points field) | No (gitignored) |

**Skills** (slash commands) perform a full merge: local values always win
over shared values. **Hooks** (background scripts) read only `user_prefix`
and `branch_excludes` from the local file. Project-wide settings are locked
to the shared file so team-wide quality gates stay consistent regardless of
individual developer preferences.

---

## Quick Start

1. Copy `jira-workflow.example.json` to your project root as `.jira-workflow.json`.
2. Set `jira_projects` to your Jira project key(s) (e.g. `["MYPROJ"]`) and
   `default_project` to which one to use when a skill needs a project and none is
   given (e.g. `"MYPROJ"`).
3. Optionally copy `jira-workflow.local.example.json` as
   `.jira-workflow.local.json` and set your `user_prefix`.

---

## Shared Config (`.jira-workflow.json`)

Existing single-project configs using `jira_project` (instead of `jira_projects`/`default_project`)
keep working, unmigrated. Every skill and hook treats `jira_project` as a single-entry
project list. Run `/jira-workflow:jira-setup` to migrate to the new fields when ready.

```json
{
  "jira_projects": ["MYPROJ"],
  "default_project": "MYPROJ",
  "agile_stance": "pragmatic",
  "points_scale": "tshirt",
  "require_epic_link": true,
  "sprint_auto_add": false,
  "branch_excludes": [
    "main",
    "master",
    "develop",
    "release/*",
    "hotfix/*"
  ],
  "github_repo": "https://github.com/org/repo"
}
```

### Options

| Key               | Required | Default             | Description                                                               |
| ----------------- | -------- | ------------------- | ------------------------------------------------------------------------- |
| `jira_projects`   | Yes      | —                   | Jira project key(s) this repo tracks (e.g. `["MYPROJ"]`, `["WEB","API"]`) |
| `default_project` | Yes      | —                   | Which configured project to use when a skill needs one and none is given  |
| `agile_stance`    | No       | `pragmatic`         | Quality gate behavior (see below)                                         |
| `points_scale`    | No       | `tshirt`            | Default story point scale (`tshirt`, `fibonacci`, `linear`, `none`)       |
| `issue_types`     | No       | `{}`                | Per-issue-type overrides; see below                                       |
| `require_epic_link` | No     | `true`              | Whether "linked to a parent Epic" is a DoR criterion                      |
| `sprint_auto_add` | No       | `false`             | Silently add issues to active sprint on `jira-start`                      |
| `branch_excludes` | No       | `["main","master"]` | Branch names/globs that skip all hook checks                              |
| `github_repo`     | No       | —                   | GitHub repository URL; used by `jira-routine` for remote git context      |

### `branch_excludes`

Branches matching any of these patterns are ignored by all hooks (commit
trailer check, branch detector, context monitor). Use standard glob
syntax: `*` matches any characters, `?` matches one character.

```json
"branch_excludes": ["main", "master", "develop", "release/*", "chore/*"]
```

### `agile_stance`

| Value        | Behavior                                             |
| ------------ | ---------------------------------------------------- |
| `textbook`   | Enforces DoR, DoD, INVEST. Blocks on gaps.           |
| `pragmatic`  | Surfaces gaps as warnings. Never blocks. *(default)* |
| `structural` | Enforces issue format only. Relaxed about process.   |

---

## Local Config (`.jira-workflow.local.json`)

Per-developer settings. Add `.jira-workflow.local.json` to your project's
`.gitignore` so it is never committed.

```json
{
  "user_prefix": "jsmith",
  "branch_excludes": ["scratch/*", "personal/*"],
  "agile_stance": "textbook"
}
```

### Options

| Key               | Description                                                                    |
| ----------------- | ------------------------------------------------------------------------------ |
| `user_prefix`     | Your username prefix for branch names (e.g. `jsmith` → `jsmith/PROJ-123-desc`) |
| `branch_excludes` | Additional branches to skip. Merged with, not replacing, the project list      |
| `agile_stance`    | Personal override for quality gate behavior (skills only — see note below)     |
| `points_scale`    | Personal override for story point scale (skills only — see note below)         |
| `require_epic_link` | Personal override for the epic-link DoR criterion (skills only)              |
| `sprint_auto_add` | Personal override for sprint auto-add behavior (skills only — see note below)  |

> **Hooks vs. skills:** Same distinction as at the top of this doc. Hooks
> (`commit-validator`, `branch-detector`, `context-monitor`) ignore local
> overrides of `agile_stance`, `points_scale`, and `sprint_auto_add`, and
> always use the shared file's values. Skills honor them.

---

## Cache File (`.jira-workflow.cache.json`)

Per-developer, gitignored, and fully machine-generated — don't hand-edit it. It stores
Jira metadata that would otherwise mean a live API call every time a skill needs it:
valid workflow transitions and the story-points custom field.

`jira-setup` creates and seeds this file. Other skills read it before falling back to a
live Jira lookup, and write back anything they discover, so the cache fills in over
time.

Skills never read or write this file directly — they go through
`scripts/jw-cache.sh`, which handles the read-modify-write merge, creates the
file when absent, and refreshes `cached_at`. See
`references/helper-scripts.md` for the contract.

```json
{
  "cloud_id": "abc123-...",
  "transitions": {
    "MYPROJ": {
      "Story": { "In Progress": { "Done": "31" } }
    }
  },
  "story_points_field": {
    "MYPROJ": {
      "Story": { "field_id": "customfield_10016", "field_name": "Story Points", "type": "number" }
    }
  },
  "cached_at": "2026-08-17T00:00:00Z"
}
```

- `cloud_id` — the Atlassian site ID, discovered once via
  `getAccessibleAtlassianResources`. Every MCP Atlassian call needs it.

`transitions` and `story_points_field` are both keyed by project, then issue
type. Jira scopes workflows and fields per project, not just per issue type.

- `transitions` — current status → target status → transition ID.
- `story_points_field` — the custom field used for story points, plus its
  type (`number` or `option`) and, for `option` fields, the Jira option IDs.

### `issue_types`

One project can estimate some issue types and not others. It can also use a
different scale per type. `issue_types` sets `points_scale` per type.
`points_scale` stays the default for every type that names no scale.

```json
{
  "points_scale": "tshirt",
  "issue_types": {
    "Story":   { "points_scale": "fibonacci" },
    "Support": { "points_scale": "none" }
  }
}
```

Match the issue type name exactly, as Jira spells it.

The map merges per type. `.jira-workflow.local.json` can override one type and
leave the rest of the shared map in place. Overrides apply to every configured
project.

Set a per-type scale when the cached points field does not match the project
scale. A numeric field under a T-shirt project is the common case. The plugin
reports that mismatch and does not convert between scales: a size label and a
number are different measures.
