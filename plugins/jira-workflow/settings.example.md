# Jira Workflow Plugin — Configuration

jira-workflow uses three JSON files at your **project root** (the directory
where you run Claude Code): two you configure, one it generates.

| File                        | Purpose                                                  | Committed?      |
| --------------------------- | -------------------------------------------------------- | --------------- |
| `.jira-workflow.json`       | Shared project settings                                  | Yes             |
| `.jira-workflow.local.json` | Per-developer overrides                                  | No (gitignored) |
| `.jira-workflow.cache.json` | Cached Jira metadata (transitions, field roles, sprints) | No (gitignored) |

**Skills** (slash commands) perform a full merge: local values always win
over shared values. **Hooks** (background scripts) read only `user_prefix`
and `branch_excludes` from the local file. They read project-wide settings
from the shared file only, so team-wide quality gates stay consistent
regardless of individual developer preferences.

---

## Quick Start

1. Copy `jira-workflow.example.json` to your project root as `.jira-workflow.json`.
2. Set `jira_projects` to your Jira project key(s) (e.g. `["MYPROJ"]`). Set
   `default_project` to the key that a skill uses when it needs a project and
   none is given (e.g. `"MYPROJ"`).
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

| Key                 | Required | Default             | Description                                                               |
| ------------------- | -------- | ------------------- | ------------------------------------------------------------------------- |
| `jira_projects`     | Yes      | —                   | Jira project key(s) this repo tracks (e.g. `["MYPROJ"]`, `["WEB","API"]`) |
| `default_project`   | Yes      | —                   | Which configured project to use when a skill needs one and none is given  |
| `agile_stance`      | No       | `pragmatic`         | Quality gate behavior (see below)                                         |
| `points_scale`      | No       | `tshirt`            | Default story point scale (`tshirt`, `fibonacci`, `linear`, `none`)       |
| `issue_types`       | No       | `{}`                | Per-issue-type overrides; see below                                       |
| `projects`          | No       | `{}`                | Per-project overrides; see below                                          |
| `require_epic_link` | No       | `true`              | Whether "linked to a parent Epic" is a DoR criterion                      |
| `sprint_auto_add`   | No       | `false`             | Silently add issues to active sprint on `jira-start`                      |
| `branch_excludes`   | No       | `["main","master"]` | Branch names/globs that the commit trailer check and branch detector skip |
| `github_repo`       | No       | —                   | GitHub repository URL; used by `jira-routine` for remote git context      |
| `hierarchy`         | No       | `{}`                | Hierarchy alignment settings; see below                                   |
| `type_guide_dir`    | No       | —                   | Directory of type guides that override the shipped ones                   |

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
leave the rest of the shared map in place. A top-level `issue_types` applies to
every configured project. To limit it to one project, scope it with `projects`.

Set a per-type scale when the cached points field does not match the project
scale. A numeric field under a T-shirt project is the common case. The plugin
reports that mismatch. It does not convert between scales, because a size label
and a number are different measures.

### `projects`

A repo can track more than one Jira project, and two projects rarely run the
same process. `projects.<KEY>` overrides four settings for one project:
`agile_stance`, `points_scale`, `require_epic_link`, and `sprint_auto_add`.
It also takes its own `issue_types` map.

```json
{
  "jira_projects": ["WEB", "API"],
  "default_project": "WEB",
  "agile_stance": "pragmatic",
  "points_scale": "tshirt",
  "issue_types": { "Story": { "points_scale": "fibonacci" } },

  "projects": {
    "API": {
      "agile_stance": "textbook",
      "points_scale": "none"
    }
  }
}
```

Resolution runs most specific first. It uses two ladders, because only
`points_scale` has a per-type dimension.

`agile_stance`, `require_epic_link`, `sprint_auto_add`:

| Order | Source                     |
| ----- | -------------------------- |
| 1     | `projects.<project>.<key>` |
| 2     | the top-level key          |
| 3     | the built-in default       |

`points_scale`:

| Order | Source                                               |
| ----- | ---------------------------------------------------- |
| 1     | `projects.<project>.issue_types.<type>.points_scale` |
| 2     | `projects.<project>.points_scale`                    |
| 3     | `issue_types.<type>.points_scale`                    |
| 4     | `points_scale`                                       |
| 5     | `tshirt`                                             |

Project beats type. In the example above, `API/Story` resolves to `none`, not
`fibonacci`: API does not estimate, and that statement covers every type API
holds.

Specificity beats file. A per-project value in `.jira-workflow.json` wins over
a top-level value in `.jira-workflow.local.json`. To override one project
locally, name that project in the local file.

The other keys stay flat. `user_prefix` is per developer, and `jira_projects`
and `default_project` describe the set of projects rather than one member.

The plugin ignores an entry for a project that `jira_projects` does not list,
so a stale entry cannot break every skill in the repo.

### `branch_excludes`

The commit trailer check and the branch detector ignore branches that match any
of these patterns. The session-start hook and the context monitor run on every
branch. A context monitor opt-out uses the skip file instead (see the README).
Use standard glob syntax: `*` matches any characters, `?`
matches one character.

```json
"branch_excludes": ["main", "master", "develop", "release/*", "chore/*"]
```

### `agile_stance`

| Value        | Behavior                                              |
| ------------ | ----------------------------------------------------- |
| `textbook`   | Enforces DoR, DoD, INVEST. Blocks on gaps.            |
| `pragmatic`  | Surfaces gaps as warnings. Never blocks. *(default)*  |
| `structural` | Enforces issue format only. Does not enforce process. |

### `hierarchy`

Settings for hierarchy alignment, which compares each issue with the containers above it. The `jira-align` skill reads these keys each time it runs.

Only this shared file supplies them. The local file ignores them, so every teammate gets the same answer.

| Key                           | Default                                      | Effect                                             |
| ----------------------------- | -------------------------------------------- | -------------------------------------------------- |
| `anchor_type`                 | the highest level in the project's types     | Type name where a chain counts as complete         |
| `required_sections`           | the table in `references/hierarchy.md`       | Sections each container type must hold; see below  |
| `hard_signals.priorities`     | `["Highest", "High"]`                        | Priorities that never demote an issue              |
| `hard_signals.types`          | `["Incident"]`                               | Types that never demote an issue                   |
| `hard_signals.due_soon_days`  | `7`                                          | Due-date window, in days                           |
| `hard_signals.blocks_phrases` | `["blocks"]`                                 | Outward link phrases that mean "this issue blocks" |
| `priority_order`              | `["Highest","High","Medium","Low","Lowest"]` | Priority names, most urgent first                  |
| `priority_unset`              | `["Medium"]`                                 | Priority names that inherit during container triage |
| `intake_types`                | `["Support", "Incident"]`                    | Types that never need a parent                     |

`hierarchy.priority_unset` takes an array of strings. A missing or listed priority inherits the nearest ancestor's set priority.
If the chain has no set priority, the ranker uses Medium. Set `priority_unset` to `[]` to give an explicit Medium its own rank.

`anchor_type` is a type name, such as `Program`. The script resolves it to a level through the project's issue types. A name that matches no type is an error.

When more than half the pile is `partial`, the anchor is probably too high.
The warning names the types where the partial chains end, with the count of issues for
each. Set `anchor_type` to one of them.

```json
"hierarchy": {
  "anchor_type": "Program",
  "intake_types": ["Support", "Incident", "Vulnerability"]
}
```

`required_sections` maps a type name to an array of section keys:

```json
"required_sections": { "Program": ["purpose", "kpis", "in_scope"], "*": ["purpose", "ends_when"] }
```

- Each array holds only `purpose`, `kpis`, `in_scope`, `out_of_scope`, `decisions`, `ends_when`, and `admission_test`. An unknown key is a config error.
- A listed type replaces its own default whole. Unlisted types keep their defaults.
- The key `"*"` sets the rule for any container with no entry of its own. Its built-in default is `["purpose"]`.
- An empty array requires nothing.

`review` holds the settings of the hierarchy review (`jw-review.sh`). Like the rest of `hierarchy`, it comes from the shared file only:

```json
"review": { "stale_days": 60, "max_children": { "Epic": 15 }, "report_issue": "PROJ-1" }
```

| Key                      | Default                                                         | Meaning                                                                                                                             |
| ------------------------ | --------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| `catch_all_label`        | `"catch-all"`                                                   | The label that marks a container as a catch-all.                                                                                    |
| `catch_all_sections`     | `["purpose", "admission_test"]`                                 | The section keys that a catch-all must hold. It replaces `required_sections` for that issue.                                        |
| `catch_all_hints`        | `["improvement", "misc", "general", "one-off", "toil", "debt"]` | Words in a title that suggest an unmarked catch-all.                                                                                |
| `stale_days`             | `90`                                                            | Days without an update before an open container with open children is stale.                                                        |
| `empty_grace_days`       | `14`                                                            | Days that a new container may stay empty before it is a finding.                                                                    |
| `max_children_catch_all` | `40`                                                            | The open-child count above which a catch-all is too large.                                                                          |
| `report_issue`           | `null`                                                          | A key such as `PROJ-1`. No skill reads this key now, because no routine runs the review. It stays so that an existing config loads. |
| `max_age_days`           | `{"Epic": 180, "Project": 365}`                                 | Days after creation before an open container of that type is long-running.                                                          |
| `max_children`           | `{"Epic": 20, "Project": 30}`                                   | The open-child count above which a container of that type is too large.                                                             |

- The two maps merge with the defaults key by key. An entry for a new type, such as `"Program": 500`, adds to them.
- A value of `0` in a map exempts that type from the rule.
- An array replaces its default whole. A `null` value counts as unset.
- Every number is a non-negative integer. An invalid value is a config error that names the key.

### `mirror`

The mod keeps a local mirror of every project in `jira_projects` and ranks it by text similarity. These keys tune it. Set them in the shared file or in the local file. A local value wins by key, because each person owns a mirror.

| Key                     | Default | Meaning                                                                                   |
| ----------------------- | ------- | ----------------------------------------------------------------------------------------- |
| `max_age_hours`         | `12`    | A ranking tool syncs a mirror that is older than this many hours.                         |
| `similar_threshold`     | `0.6`   | A `similar_issues` hit at or above this similarity counts as a close match.               |
| `superseded_after_days` | `180`   | An open issue that has not changed for this many days can be superseded.                  |
| `superseded_threshold`  | `0.45`  | A newer issue at or above this similarity to an old issue makes a `superseded_scan` pair. |

- `max_age_hours` and `superseded_after_days` are numbers above 0. The two thresholds are numbers above 0 and at most 1.
- A `null` value counts as unset, and an unknown key is ignored. An invalid value is a config error that names the file and the key.

### `type_guide_dir`

The value is a directory, relative to the repository root. A file there with the same name as a shipped guide in `references/issue-types/` replaces that guide whole. See `references/hierarchy.md`.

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

| Key                      | Description                                                                                         |
| ------------------------ | --------------------------------------------------------------------------------------------------- |
| `user_prefix`            | Your username prefix for branch names (e.g. `jsmith` → `jsmith/PROJ-123-desc`)                      |
| `branch_excludes`        | Additional branches to skip. They add to the project list and do not replace it                     |
| `agile_stance`           | Personal override for quality gate behavior (skills only — see note below)                          |
| `points_scale`           | Personal override for story point scale (skills only — see note below)                              |
| `require_epic_link`      | Personal override for the epic-link DoR criterion (skills only)                                     |
| `sprint_auto_add`        | Personal override for sprint auto-add behavior (skills only — see note below)                       |
| `issue_types`            | Personal per-issue-type overrides; merges per type with the shared map                              |
| `projects`               | Personal per-project overrides; merges per project with the shared map                              |
| `type_guide_dir`         | A personal guide directory. The local value wins, as for other keys                                 |
| `routine_environment_id` | Your cloud environment id for `jira-routine`. Unset: the skill reads it from an existing routine    |
| `routine_model`          | The model id `jira-routine` gives a new routine. Unset: the skill reads it from an existing routine |

The local file ignores the `hierarchy` block, so a personal setting cannot split the team's results.

> **Hooks vs. skills:** This is the same distinction as at the top of this doc. Hooks
> (`commit-validator`, `branch-detector`, `context-monitor`) ignore local
> overrides of `agile_stance`, `points_scale`, and `sprint_auto_add`, and
> always use the shared file's values. Skills honor them.

### `codex_offload`

By default, backlog grooming and hierarchy review send Jira text to your configured Codex provider when the plugin is ready.
Grooming sends scoped issue text, field values, and rules. Hierarchy review sends the complete checked digest, including candidate descriptions.

Set `codex_offload` in `.jira-workflow.local.json` to opt out. The helper ignores this key in the shared file.
Set `enabled` to `false` to keep every project local. To keep specific projects local, list their keys in `disabled`.

```json
{ "codex_offload": { "disabled": ["DEMO"] } }
```

Use a boolean for `enabled` and an array of strings for `disabled`.
If any contributing project opts out, the whole batch stays local.

The main thread runs the companion through Bash in a fresh Codex thread. It retains task state and output under `$CLAUDE_PLUGIN_DATA/state` or in the temporary `codex-companion` directory.
Your provider's retention policy also applies. Read-only mode restricts writes but permits file reads.
Keep the project local if its policy requires enforced read isolation.
Run `jw-config.sh codex-offload [project]` to print `yes` or `no`. The command uses the default project when you omit the argument.

---

## Cache File (`.jira-workflow.cache.json`)

This file is per-developer, gitignored, and fully machine-generated. Do not hand-edit it. It stores
Jira metadata that would otherwise mean a live API call every time a skill needs it.
The metadata covers valid workflow transitions, the field role registry (story points,
sprint, and epic link), and the sprints of each project. The metadata also covers a
snapshot of each issue's parent and status, and the Atlassian cloud ID.

`jira-setup` creates and seeds this file. Other skills read it before falling back to a
live Jira lookup. They write back anything they discover, so the cache fills in over
time.

Skills never read or write this file directly. They use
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
  "fields": {
    "MYPROJ": {
      "Story": {
        "points": { "field_id": "customfield_10016", "field_name": "Story Points", "type": "number" },
        "epic_link": { "field_id": null }
      },
      "*": {
        "sprint": { "field_id": "customfield_10020", "field_name": "Sprint" }
      }
    }
  },
  "sprints": {
    "MYPROJ": {
      "known": [
        { "id": 18155, "name": "Week 37", "state": "active", "boardId": 1811,
          "startDate": "2026-09-08T16:14:53.293Z", "endDate": "2026-09-15T16:14:47.000Z" }
      ],
      "refreshed_at": "2026-09-10T00:00:00Z"
    }
  },
  "cached_at": "2026-08-17T00:00:00Z"
}
```

- `cloud_id` — the Atlassian site ID, discovered once via
  `getAccessibleAtlassianResources`. Every MCP Atlassian call needs it.

`transitions` and `fields` are both keyed by project, then issue type. Jira
scopes workflows per project, not only per issue type.

- `transitions` — current status → target status → transition ID.
- `fields` — a **role** registry: which Jira field plays which part in this
  project. Roles are `points`, `sprint`, and `epic_link`. Jira custom field
  definitions are site-global, so an id alone does not say what a project uses
  it for. The role mapping is the part worth caching.

  A role Jira scopes to the project sits under the type key `*`. A lookup
  falls through to it. `sprint` is the one such role today.

  `{"field_id": null}` records that no field on that type carries the role. It
  is an answer, not a gap. Without it, a project with no epic-link field
  re-runs the `fields: ["*all"]` discovery fetch every run.

  Earlier versions wrote `story_points_field` and `sprint_field` as top-level
  sections. Both are still read, so an existing cache needs no migration.

- `sprints` — every sprint the project is known to have, stored exactly as
  Jira returns it, plus a per-project `refreshed_at`. Future sprints come
  along for free.

  The plugin trusts a cached `state` only until the active sprint's `endDate`.
  After that date, the lookup reports a miss and the caller asks Jira. `endDate`
  is the *planned* end. A sprint closes when a person closes it, so it routinely
  runs late. The bound is a freshness check, not a verdict on the sprint.
