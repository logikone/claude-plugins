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
a project's board, not to an issue type, so a second level would misrepresent
where the value comes from. Passing an issue type is a usage error, not a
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

### Discovering the sprint field

There is no board or sprint endpoint on the current Atlassian MCP surface —
`mcp__claude_ai_Atlassian__fetch` takes an ARI, not an arbitrary REST path —
so the sprint field id has to be read off an issue. On a `sprint-field get`
miss:

1. `searchJiraIssuesUsingJql` with
   `project = {project} AND (sprint in openSprints() OR sprint in closedSprints())`
   and `maxResults: 1`, to find any issue that has ever been in a sprint.
2. `getJiraIssue` on that key with **no field filter**, then find the field
   whose value is an array of objects each carrying both `boardId` and
   `state` (`active` / `closed` / `future`). That shape is unique to the
   sprint field — no other custom field on a Jira issue looks like it. Match
   on the shape, not on a field id: `customfield_10020` is common but not
   universal.
3. Record it, so the two calls above are a one-time cost per project:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprint-field put <project> '{"field_id":"...","field_name":"Sprint"}'
   ```

Each entry in that array is a full sprint object — `id`, `name`, `state`,
`boardId`, `goal`, `startDate`, `endDate`, and `completeDate` once closed.
That is the whole reason no board call is needed: the active sprint is the
entry with `state == "active"`, and the array itself is the issue's sprint
history. Always filter on `state`; never take the first or last element,
because an issue that carried over holds several entries at once.

If step 1 returns nothing, the project has never had a sprint — say so rather
than reporting a cache problem. A project with no board is a legitimate
configuration, not an error state.

`get` never writes, so read-only skills can call it safely. After a live
lookup resolves a miss, call `put` to record it; `put` merges into the
existing file, creates it when absent, and refreshes `cached_at`. To record
several transitions at once, loop `put`.

A missing or corrupt cache file reads as a miss rather than an error. The
cache is a performance layer — every caller keeps its live-Jira fallback.
