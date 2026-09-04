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
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" cloud-id get
```

Every lookup is keyed by project first, then issue type — Jira scopes workflows
and fields per project. The issue key's prefix is its project (`API-42` →
`API`).

- **Exit 0:** stdout is the cached value. `points-field get` prints the whole
  field object as compact JSON; read `field_id`, `type`, and `values` from it.
- **Exit 1:** cache miss, empty stdout. Fall back to the live Jira call.
  A miss means **unknown**, not **absent**: `transition put` writes one
  `<to>` per call, so a from-status's recorded targets are only as complete
  as what earlier runs happened to write. Never read a missing key as proof
  that the workflow has no such transition — only the live transition list
  can establish that.
- **Exit 2:** usage error — a wrong argument count, not a miss.

`get` never writes, so read-only skills can call it safely. After a live
lookup resolves a miss, call `put` to record it; `put` merges into the
existing file, creates it when absent, and refreshes `cached_at`. To record
several transitions at once, loop `put`.

A missing or corrupt cache file reads as a miss rather than an error. The
cache is a performance layer — every caller keeps its live-Jira fallback.
