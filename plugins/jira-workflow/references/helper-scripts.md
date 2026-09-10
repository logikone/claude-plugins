# Helper Scripts

Two scripts hold the config and cache logic every skill needs. Call them
instead of reading or writing `.jira-workflow.json`, `.jira-workflow.local.json`,
or `.jira-workflow.cache.json` by hand — hand-rolled merges drift, and the
cache write is a read-modify-write that is easy to get wrong.

Both need `Bash` in the skill's `allowed-tools`.

## `jw-config.sh` — resolved settings

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh"                    # merged config as JSON
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" get agile_stance   # one value
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" resolve-project WEB # validate a project key
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" key-pattern        # (WEB|API)-[0-9]+
```

Full merge of the shared and local files, local wins, resolved from the project
root rather than the caller's working directory. The legacy single-project
`jira_project` key normalizes into `jira_projects` + `default_project`, so
never read `jira_project` directly.

`get` prints array values one per line and exits 1 if the key has no value.
A falsy value like `sprint_auto_add: false` is a value, not a miss.

`resolve-project [KEY]` returns KEY if given, otherwise `default_project`,
and exits 2 if the project is not in `jira_projects`. Use it for every
project-key argument — it is the rejection guard, not just a lookup.

This is not `hooks/scripts/load-config.sh`. That one reads project-wide
settings from the shared file only, so a developer's local file cannot weaken
a team-wide quality gate. Hooks use it; skills use `jw-config.sh`.

## `jw-cache.sh` — cached Jira metadata

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" transition get WEB Story Backlog "In Progress"
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" transition put WEB Story Backlog "In Progress" 31
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" points-field get WEB Story
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" points-field put WEB Story '{"field_id":"customfield_10016","field_name":"Story Points","type":"number"}'
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprint-field get WEB
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprint-field put WEB '{"field_id":"customfield_10020","field_name":"Sprint"}'
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" cloud-id get
```

`transition` and `points-field` are keyed by project first, then issue type —
Jira scopes workflows and fields per project. The issue key's prefix is its
project (`API-42` → `API`).

`sprint-field` is keyed by **project alone**. Jira scopes the sprint field to
a board, not to an issue type. Passing an issue type is a usage error, not a
miss.

- **Exit 0:** stdout is the cached value. `points-field get` prints the whole
  field object as compact JSON; read `field_id`, `type`, and `values` from it.
- **Exit 1:** cache miss, empty stdout. Fall back to the live Jira call.
  A miss means **unknown**, not **absent**: `transition put` writes one
  `<to>` per call, so a from-status's recorded targets are only as complete
  as what earlier runs happened to write. Never read a missing key as proof
  that the workflow has no such transition — only the live transition list
  can establish that.
- **Exit 2:** usage error — a wrong argument count, not a miss.

### `points-scale <issue type>`

Prints the story-point scale for one issue type in one project. Most specific
wins:

1. `projects.<project>.issue_types.<type>.points_scale`
2. `projects.<project>.points_scale`
3. `issue_types.<type>.points_scale`
4. `points_scale`
5. `tshirt`

Project beats type. A project that does not estimate says so about every type
it holds, so `projects.API.points_scale: "none"` wins over a cross-project
`issue_types.Story: "fibonacci"` for `API/Story`.

The project argument is optional and defaults to `default_project`. Pass it
whenever the skill has one, which is always: the same value already goes to
`points-field get`.

Always exits 0. An issue type the config never names is not an error. It is
the common case, and it means "use the default".

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" points-scale Story DEMO
```

`get <key> [project]` resolves the same way for `agile_stance`,
`require_epic_link`, and `sprint_auto_add`. Every other key stays flat.

Note the argument order: `jw-cache.sh` takes the project first, this script
takes it last. The two tools have different contracts, and the trailing
position keeps single-argument call sites working.

Resolve the scale before the points field. On `none` that type has no
criterion to check, so the field lookup and the points read are both dead
work.

### Discovering the sprint field

This tool surface has no board or sprint endpoint.
`mcp__claude_ai_Atlassian__fetch` takes an ARI, not a REST path. Read the
sprint field id off an issue instead. On a `sprint-field get` miss:

1. Call `searchJiraIssuesUsingJql` with `maxResults: 1` and
   `project = {project} AND (sprint in openSprints() OR sprint in closedSprints())`.
   This finds an issue that has been in a sprint.
2. Call `getJiraIssue` on that key with `fields: ["*all"]`. The filter is
   required, not optional: with `fields` absent, Jira returns a fixed
   default set that holds no custom field at all, so the sprint array cannot
   be in the response and the scan below has nothing to match. See "Fetching
   Custom Fields" in `references/conventions.md`. Find the field
   whose value is an array of objects. Each object carries both `boardId`
   and `state` (`active`, `closed`, or `future`). No other field on a Jira
   issue has this shape. Match the shape, not a field id.
   `customfield_10020` is common, but not universal.
3. Record the field. The two calls above then cost nothing per run:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprint-field put <project> '{"field_id":"...","field_name":"Sprint"}'
   ```

Each entry in the array is a full sprint object: `id`, `name`, `state`,
`boardId`, `goal`, `startDate`, `endDate`, and `completeDate` once closed.
No board call is needed. The active sprint is the entry with
`state == "active"`. The array is also the issue's sprint history. Always
filter on `state`. Never take the first or last element, because a
carried-over issue holds several entries.

If step 1 returns no issue, the project has never had a sprint. Say so. Do
not report a cache problem. A project with no board is a valid setup.

`get` never writes, so read-only skills can call it safely. After a live
lookup resolves a miss, call `put` to record it; `put` merges into the
existing file, creates it when absent, and refreshes `cached_at`. To record
several transitions at once, loop `put`.

A missing or corrupt cache file reads as a miss rather than an error. The
cache is a performance layer — every caller keeps its live-Jira fallback.
