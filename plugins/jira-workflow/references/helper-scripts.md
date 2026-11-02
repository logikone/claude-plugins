# Helper Scripts

Two scripts hold the config and cache logic every skill needs. Call them
instead of reading or writing `.jira-workflow.json`, `.jira-workflow.local.json`,
or `.jira-workflow.cache.json` by hand — hand-rolled merges drift, and the
cache write is a read-modify-write that is easy to get wrong.

`jw-resolve.sh`, `jw-gh-evidence.sh`, and `jw-parent-walk.sh` below bundle
common call sequences against these two, for the same reason: a hand-rolled
sequence drifts, and a skill that repeats a fallback chain inline is a
second place to get the exit-code contract wrong. `jw-dor.sh` runs the
Definition of Ready check on top of them.

All six need `Bash` in the skill's `allowed-tools`.

## `jw-config.sh` — resolved settings

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh"                    # merged config as JSON
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" get agile_stance   # one value
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" resolve-project WEB # validate a project key
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" key-pattern        # (WEB|API)-[0-9]+
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" root                # dir that holds the config
```

Full merge of the shared and local files, local wins, resolved from the project
root rather than the caller's working directory. The legacy single-project
`jira_project` key normalizes into `jira_projects` + `default_project`, so
never read `jira_project` directly.

`get` prints array values one per line and exits 1 if the key has no value.
A falsy value like `sprint_auto_add: false` is a value, not a miss.

A config file that is not exactly one JSON object stops every subcommand with
exit 2 and a message that names the file. A skill writes to Jira, so it must
not guess a project from a config it cannot read. The hooks read the same file
as `{}` instead, because a hook must never fail.

The same stop applies to a value of the wrong type in `jira_projects`,
`jira_project`, `default_project`, or `branch_excludes`. `jira_projects` and
`branch_excludes` take an array of strings. `jira_project` and
`default_project` take a string. The message names the file and the key. A
`null` value counts as unset. The hooks drop such a value and read the key as
unset. `projects` and `issue_types` are not checked: a wrong type there falls
back to the defaults.

`resolve-project [KEY]` returns KEY if given, otherwise `default_project`,
and exits 2 if the project is not in `jira_projects`. Use it for every
project-key argument — it is the rejection guard, not only a lookup.

`root` prints the directory the config files live in. Ask for it before you
read or write a config file. Never run `git rev-parse --show-toplevel` for
this: a linked worktree has its own toplevel but shares the main checkout's
`.git` directory, and the shared config sits beside that directory. The bare
git command reads no config in a worktree and substitutes the `MYPROJ`
placeholder, which fails silently under a wrong project key.

The worktree fallback tests `.jira-workflow.json` only. The shared file
carries `jira_projects`, so a local file alone cannot make a root configured.
A worktree that carries its own shared file keeps its own root, and so does a
worktree of an unconfigured repo. A worktree that holds only
`.jira-workflow.local.json` resolves to the main checkout, which drops that
local file.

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
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" field get WEB Story epic_link
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" field put WEB Story epic_link '{"field_id":"customfield_10014"}'
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" field ids WEB
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprints get PROJ
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprints active PROJ
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue get PROJ-1007
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-status PROJ-1007 Done
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-parent PROJ-1007 PROJ-997
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-child-status PROJ-997 PROJ-1007 Done
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" forget field WEB Story points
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

### The field role registry

`field` records **which Jira field plays which role** in a project. A role is
what the field is for: `points`, `sprint`, `epic_link`. Those three are the
whole list. An unknown role is a usage error. A typo would otherwise write an
entry nothing reads, and the caller would rediscover on every run with no
symptom to notice.

Do not cache Jira field *definitions*. They are site-global —
`customfield_10014` means one thing across the whole instance. What varies per
project is the role mapping, and that is what this holds.

`points-field` and `sprint-field` are aliases for the `points` and `sprint`
roles. Either spelling works.

Keys run project, then issue type, then role. A role that Jira scopes to the
project rather than the issue type uses the type key `*`, and `get` falls
through to `*` when the exact type has no entry. `sprint` is project-scoped,
so writing it under a real issue type is a usage error: filed under `Story` it
would resolve for stories and miss every other type.

**Record an absence.** When discovery establishes that a project has no field
for a role, write the absence:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" field put WEB Story epic_link '{"field_id":null}'
```

`get` then prints `{"field_id":null}` and exits **0**. That is a hit. Read
`field_id`, find null, and skip the criterion. Do not rediscover.

Lazy discovery cannot converge without this. A project with no epic-link field
has nothing to write, so a plain miss sends the next run back through the
`fields: ["*all"]` fetch, forever. The absence marker is the only way to
remember that the answer was already looked up and was "none".

### Listing every cached field id

`field ids <project>` prints every field id the cache holds for the project,
one per line, sorted and without duplicates. It covers every issue type and
every role, and it reads the pre-registry sections too. A role recorded as
absent has no id and adds nothing. Exit 1 with empty stdout means the project
has no cached field.

A list skill needs this before its first query. `searchJiraIssuesUsingJql`
returns no custom field unless `fields` names it, and the skill cannot know
the issue types in the results until the query returns. The skill names every
cached id up front, then resolves the scale and the field per type from the
results. See "Fetching Custom Fields" in `references/conventions.md`.

### `forget <section>`

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" forget field WEB Story points
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" forget transition WEB Story
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" forget transition WEB
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" forget sprints PROJ
```

Invalidation is explicit. No TTL applies, because a field id almost never
changes and a schedule would re-fetch to find the same answer.

Call `forget` when Jira contradicts the cache: a write rejects a cached field
id, or a transition id is no longer valid. Rediscover, then `put`. That is the
only case the cache cannot detect on its own.

`forget transition` with no issue type drops the whole project.

### `issue` — the parent-chain cache

`issue` holds one snapshot per issue key so jira-done's parent-chain walk
does not re-fetch the whole ancestor chain, or re-run the same JQL, on every
close: `parent` (a key, or `null` for a root issue with no epic), `status`,
and a `children` map of child key to last-known status.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue get PROJ-1007
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue put PROJ-1007 '{"parent":"PROJ-997","status":"In Progress","children":{}}'
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-status PROJ-1007 Done
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-parent PROJ-997 null
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-child-status PROJ-997 PROJ-1007 Done
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" forget issue PROJ-1007
```

Every write here is a targeted patch, not a put-the-whole-record
read-modify-write — invalidation happens on write, not on a schedule. A
transition writes the new status the moment it happens, so the parent walk
never reads a status staler than its own last write. `set-parent` accepts
the literal string `null` and records it as a hit, the same way `field put
... '{"field_id":null}'` does: a root issue's missing parent is a resolved
fact, not a gap to keep rediscovering.

`get` returns the whole record as compact JSON, or exits 1 when the key has
never been written at all. A record written by `set-status` alone (no
`set-parent` yet) is still a hit — read it, find no `parent` key, and
resolve the parent live, same as any other missing field.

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

An issue type the config never names is not an error. It is the common case,
and it means "use the default". The script exits 2 only when a config file is
not a JSON object, or a project or branch key has the wrong type.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" points-scale Story PROJ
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

### Resolving the active sprint

Use this everywhere an active sprint is needed. Do not write the JQL inline.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprints active <project>
```

**Exit 0:** stdout is the active sprint object. Read `id` and `name` from it.
Make no Jira call.

**Exit 1:** resolve it live, then record it.

1. Query with `searchJiraIssuesUsingJql`, bounded:

   ```jql
   project = {project} AND sprint in openSprints() ORDER BY created DESC
   ```

   Pass `maxResults: 1` and the resolved sprint field id in `fields`. The
   The bound is the point. The sprint field holds every sprint an issue has
   ever been in. A long-carried issue brings 15 to 23 entries of its own. One
   observed run read 38 issues to learn one sprint id. That cost grows every
   sprint, and every run pays it.

2. Read the sprint array off the returned issue. Take the entry whose `state`
   is `active`.

3. If the single result has no `active` entry, widen to `maxResults: 5` and
   scan. The newest issue can sit in a future sprint only.

4. Record every entry in the array, unchanged:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" sprints put <project> '<the sprint array>'
   ```

   Store the array as Jira returned it. Future sprints come along for free and
   cost nothing.

   `put` takes the array, not one sprint. `sprints active` prints a single
   object, and `put` accepts that object as a one-entry history, but the array
   is the right input: it carries the closed and future entries too. Each `put`
   replaces the project's entry. One Jira response agrees with itself about
   which sprint is active, and that agreement is what makes a cached `state`
   worth trusting.

If step 1 returns no issue, the project has no open sprint. Say so and
continue. A project without a sprint is a valid setup, not a failure.

**Why `sprints active` misses on a sprint that is still open.** It selects on
`state`. It uses `endDate` only as a freshness bound.

`endDate` is the *planned* end. A sprint closes when a person clicks. That
routinely runs late. One observed sprint closed 22 hours after its `endDate`.

Past `endDate` the command reports a miss. The caller asks Jira. The answer is
usually the same sprint. That costs one query per sprint, at the boundary.

The command compares `endDate` as an instant. Jira writes it with the board's
UTC offset, so a text compare would be wrong by up to the offset. A value that
is not a timestamp also reports a miss.

Do not select by the sprint whose date window holds *now*. That reports no
active sprint during the gap.

Never trust a cached `state` past `endDate`. `state` is the only authoritative
liveness signal, and only Jira has it.

Never infer the next sprint from a name. Sprint names are not ordered. One
project names its sprints `Week NN`, and the ordinal restarts at the year
boundary.

`get` never writes, so read-only skills can call it safely. After a live
lookup resolves a miss, call `put` to record it; `put` merges into the
existing file, creates it when absent, and refreshes `cached_at`. To record
several transitions at once, loop `put`.

A missing or unusable cache file reads as a miss rather than an error. A blank
file, invalid JSON, and JSON that is not one object all count as unusable, and
the next `put` replaces the file. The cache is a performance layer — every
caller keeps its live-Jira fallback.

Each `put` holds a lock directory, `.jira-workflow.cache.json.lock`, across its
read and write, so two sessions that share a checkout do not lose a key. The
lock never blocks long: a writer reclaims the lock of a dead holder at once,
and takes over any lock that outlives 10 seconds.

## `jw-resolve.sh` — the bundled type resolution

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-resolve.sh" WEB Story
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-resolve.sh" WEB Epic --no-sprint --no-epic
```

jira-start, jira-groom, and jira-sprint-plan each resolve the same four
values before their first live Jira fetch: `points-scale`, `points-field
get`, `field get epic_link`, and `sprint-field get`. They make those four
calls separately today. `jw-resolve.sh` makes the same four calls once and
prints one object. `jw-dor.sh` calls it:

```json
{
  "points_scale": "fibonacci",
  "points_field": {"field_id":"customfield_10016","field_name":"Story Points","type":"number"},
  "epic_link_field": {"field_id":"customfield_10014"},
  "sprint_field": null
}
```

`points_scale` always resolves — `jw-config.sh`'s ladder ends in a built-in
default — so it is always a string. Each of the other three is either an
object (a real field id, or a confirmed absence like `{"field_id":null}`) or
a bare JSON `null`. Read a bare `null` as **unresolved**, not as "this
project has none" — go through the discovery procedure in "Fetching Custom
Fields" (`references/conventions.md`) and record what you find with
`jw-cache.sh`, the same as any other cache miss.

`--no-sprint` and `--no-epic` skip resolving that field — pass them when the
run has no sprint step, or the epic criterion is off for this issue type,
the same skip a skill already makes before calling `jw-cache.sh` directly.
Skipping still returns the key, as a bare `null`, so a caller can destructure
the object the same way regardless of which flags it passed.

## `jw-dor.sh` — the Definition of Ready check

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-dor.sh" fields PROJ
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-dor.sh" check <<'JSON'
{"key":"PROJ-1234","fields":{"summary":"...","description":"...","assignee":null,
 "status":{"name":"Backlog"},"issuetype":{"name":"Story","hierarchyLevel":0},
 "customfield_10016":3,"parent":null}}
JSON
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-dor.sh" check --fetched all issue.json
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-dor.sh" check --accept acceptance_criteria issue.json
```

The DoR check is a set of rules, so a script runs it and no model call is
needed. `check` takes one issue and prints a gap report. It resolves the scale,
the stance, `require_epic_link`, and the cached field ids itself, from the
project in the issue key and the issue type. It never writes the cache.

**`fields <project>`** prints the JSON array to pass as `fields` to
`getJiraIssue`: `summary`, `description`, `status`, `issuetype`, `assignee`,
`parent`, and every field id the cache holds for the project. On a cold cache
it prints `["*all"]`, and the caller runs `check --fetched all` on that fetch. Pass `responseContentFormat: "markdown"` too, so the
description arrives as a plain string. The script also reads an ADF object.

**`check`** reads `{"key": ..., "fields": {...}}` from the file argument, or
from stdin. It also takes the `getJiraIssue` response as returned,
`{"issues":{"nodes":[issue]}}`, and reads the first node. The response carries
avatar URLs and status links, so write only what the check reads: the fields
listed above, with `assignee` set to `null` when the issue has none. The
`accountId` alone is enough for a set assignee.

A `fields` key that is missing is not the same as one that is `null`. Jira
returns a requested field that is empty as an explicit `null`, so a missing key
means the caller did not ask for it. The script reads a missing `description`
or `assignee` as empty, and a missing points or epic field as not evaluable. It exits 2 when the input is not an issue object, has no
project-prefixed `key`, or has no `fields.issuetype.name`.

| Criterion             | Rule                                                                                          |
| --------------------- | --------------------------------------------------------------------------------------------- |
| `description`         | FAIL when empty. WARN under 50 characters.                                                    |
| `acceptance_criteria` | A label alone on its line, or Given/When/Then. See below.                                     |
| `story_points`        | The cached field, else `customfield_10016`, `customfield_10028`, `story_points`, or `points`. |
| `epic_link`           | The cached field, else `customfield_10014`, `customfield_10008`, `parent`, or `epic`.         |
| `assignee`            | FAIL when null.                                                                               |

A label is `Acceptance` with or without `Criteria`, `Definition of Done`,
`DoD`, or `AC` with a colon. It counts only as the whole content of a line, in
a heading, in bold, or plain, with or without a trailing colon. A sentence that
mentions acceptance criteria is not a label. Given/When/Then counts without a
label when a line opens with Given and a Then follows on that line or a later
one. The script prints each ADF block on its own line, so a heading never
fuses with the next paragraph.

**Second opinion.** The label match is strict on purpose. An
`acceptance_criteria` gap on a non-empty description carries
`second_opinion: true`. The calling skill reads the description and applies
the review rule in "Running the DoR check" (`references/conventions.md`). When
the review accepts the text, run `check` again with
`--accept acceptance_criteria`. The script then counts the criterion as a pass
and adds a note, so the counts stay its own arithmetic. Only that criterion can
be accepted, and an empty description cannot.

Story points and the epic link skip, and drop out of `total_criteria`, when:

- the issue is epic-tier: `issuetype.hierarchyLevel` above 0, or the name
  `Epic` when `hierarchyLevel` is absent;
- `points_scale` is `none` (points), or `require_epic_link` is `false` (epic);
- the cache records no field for the role (`{"field_id":null}`);
- the cached field is absent from the issue object (the caller did not
  request it);
- a numeric scale meets an option field, or `tshirt` meets a numeric field,
  whether the field came from the cache or from the fallback scan. The script
  converts nothing. This is a config mismatch for a person to resolve. The
  same issue must get the same verdict before and after the cache records the
  field.

Each skip adds an entry to `skipped_criteria` with its reason. Dependencies is
the sixth DoR criterion. The script does not evaluate it, because it needs
cross-issue lookups. Verify it by hand.

**The report** keeps the shape `jira-start`, `jira-quality`, and `jira-work`
read: `issue_key`, `summary`, `overall` (`PASS`, `WARN`, or `FAIL`),
`agile_stance`, `gaps[]` (`criterion`, `severity`, `message`, `fixable`,
`fix_hint`), `ready_count`, `total_criteria`, `skipped_criteria[]`, and
`notes[]`. It adds `issue_type`, `resolved`, `needs_full_fetch`, and
`discovered`. `resolved` is the `jw-resolve.sh` object for the issue's type. A
fix flow reads the scale and the points field from it, so it makes no second
call. The stance does not change the report. The calling skill decides what
blocks.

**Exit 3 means refetch.** A named `fields` list holds no custom field the
cache did not name. When the cache has no field for a role and the issue
carries no candidate for it, the script cannot tell a missing field from an
empty one. It prints a partial report with `needs_full_fetch: true` and
`overall: null`, and exits 3. Fetch the issue again with `fields: ["*all"]`,
then run `check --fetched all`. Never read gaps from a partial report.

**`discovered`** lists a field the fallback scan found when the cache missed:
`points` as `{"field_id":...,"type":"number"}` and `epic_link` as
`{"field_id":...}`. A points value in an option field is not reported: writing
a size back needs the option list, so the report adds a note to run
`jira-setup`. Record each with `jw-cache.sh points-field put` or `field
put ... epic_link`, so the next run hits the cache. The script records
nothing itself. It also never records an absence. A scan that finds no field on
one issue does not prove the project has none: a team-managed orphan Story
carries neither `parent` nor `customfield_10014`.

A config the skills cannot read exits 2 and prints no report, the same as
`jw-config.sh`.

`jira-groom` keeps its own inline rubric. Handing 100 issues to the script
costs more output than checking them in context. The rubric above is the
definition, and `jira-groom` follows it.

## `jw-gh-evidence.sh` — merged-PR DoD evidence

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-gh-evidence.sh" PROJ-1234
```

jira-done's DoD check needs one fact: is there a merged PR for this issue?
`jw-gh-evidence.sh` runs the two-lookup fallback (issue-key search, then
branch-head search — the issue-key search catches a PR whose source branch
is already gone under auto-delete-branch) and prints the found PR as
`{number,title,url}` compact JSON.

- **Exit 0:** found — stdout is the PR JSON.
- **Exit 1:** `gh` ran fine; neither lookup found a merged PR.
- **Exit 2:** `gh` is missing, unauthenticated, or the call itself failed.
  This is not the same as exit 1 — an absent or broken `gh` produces the
  same empty output as a genuine no-merged-PR result, and the two mean
  opposite things. Report "could not check", never "no merged PR found".

The branch-head fallback runs only inside a git repo with a checked-out
branch. Neither condition holding is not a `gh` failure — it exits 1, the
same as "no merged PR found by either lookup", not exit 2.

## `jw-parent-walk.sh` — the bundled Step 3.5 cache walk

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-parent-walk.sh" PROJ-1234 Done
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-parent-walk.sh" PROJ-1234 Done --no-walk
```

jira-done's Step 3.5 used to run `issue set-status`, then `issue get`, then
— when a parent exists — `issue set-child-status` and `issue get` again:
four `jw-cache.sh` calls for the common case. `jw-parent-walk.sh` runs the
same four and prints one verdict:

```json
{"walked": false}
{"resolved": false, "need": "parent-lookup", "key": "PROJ-1234"}
{"resolved": true, "parent": null}
{"resolved": true, "parent": "PROJ-997", "parent_cached": true, "children": {"PROJ-1234":"Done"}, "all_known_done": true}
```

`--no-walk` records the close and stops there — pass it when the epic
criterion is off for this issue type. A `need: "parent-lookup"` result means
the parent is unknown: resolve it live, record it with `jw-cache.sh issue
set-parent`, then call this script again. `set-status` is a patch, so
re-running it costs nothing.

`parent_cached` reports whether the parent already had a cache record
*before* this call's own write — it must be read before `set-child-status`
runs, since that write upserts a missing record and would otherwise mask a
genuine miss. Treat `parent_cached: false` the same as an incomplete
`children` map: the cache cannot yet vouch for completeness, so a bounded
JQL pass is still needed even when every entry present reads `Done`.

Neither field says the parent's own DoD is met — jira-done still fetches
the parent and reads its own DoD in prose (see "Never infer a parent's DoD
from its children being done" in `skills/jira-done/SKILL.md`) before
offering to close it.
