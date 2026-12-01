# Helper Scripts

Two scripts hold the config and cache logic every skill needs. Call them
instead of reading or writing `.jira-workflow.json`, `.jira-workflow.local.json`,
or `.jira-workflow.cache.json` by hand. Hand-rolled merges drift, and the
cache write is a read-modify-write that is easy to get wrong.

`jw-resolve.sh`, `jw-gh-evidence.sh`, and `jw-parent-walk.sh` below bundle
common call sequences against these two. A hand-rolled sequence drifts, and a
fallback chain that a skill repeats inline is a second place to get the
exit-code contract wrong. `jw-dor.sh` runs the Definition of Ready check on top
of them. `jw-align.sh` runs the hierarchy alignment check the same way.

All of them need `Bash` in the skill's `allowed-tools`.

## `jw-config.sh` — resolved settings

```bash
bash "${JW_ROOT}/scripts/jw-config.sh"                    # merged config as JSON
bash "${JW_ROOT}/scripts/jw-config.sh" get agile_stance   # one value
bash "${JW_ROOT}/scripts/jw-config.sh" resolve-project WEB # validate a project key
bash "${JW_ROOT}/scripts/jw-config.sh" key-pattern        # (WEB|API)-[0-9]+
bash "${JW_ROOT}/scripts/jw-config.sh" root                # dir that holds the config
bash "${JW_ROOT}/scripts/jw-config.sh" hierarchy           # alignment settings as JSON
bash "${JW_ROOT}/scripts/jw-config.sh" mirror              # mirror settings as JSON
```

The command merges the shared and local files in full, and local wins. It
resolves them from the project root, not the caller's working directory. The
legacy single-project `jira_project` key normalizes into `jira_projects` +
`default_project`, so never read `jira_project` directly.

`get` prints array values one per line and exits 1 if the key has no value.
A falsy value like `sprint_auto_add: false` is a value, not a miss.

A config file that is not exactly one JSON object stops every subcommand with
exit 2 and a message that names the file. A skill writes to Jira, so it must
not guess a project from a config it cannot read. The hooks read the same file
as `{}` instead, because a hook must never fail.

The same stop applies to a value of the wrong type in `jira_projects`,
`jira_project`, `default_project`, or `branch_excludes`. `jira_projects` and
`branch_excludes` take an array of strings, and `jira_project` and
`default_project` take a string. The message names the file and the key. A
`null` value counts as unset. The hooks drop such a value and read the key as
unset. `projects` and `issue_types` are not checked: a wrong type there falls
back to the defaults.

`resolve-project [KEY]` returns KEY if given, otherwise `default_project`,
and exits 2 if the project is not in `jira_projects`. Use it for every
project-key argument. It is the rejection guard, not only a lookup.

`root` prints the directory the config files live in. Ask for it before you
read or write a config file. Never run `git rev-parse --show-toplevel` for
this. A linked worktree has its own toplevel, but it shares the main
checkout's `.git` directory, and the shared config sits beside that
directory. The bare
git command reads no config in a worktree and substitutes the `MYPROJ`
placeholder, which fails silently under a wrong project key.

The worktree fallback tests `.jira-workflow.json` only. The shared file
carries `jira_projects`, so a local file alone cannot make a root configured.
A worktree that carries its own shared file keeps its own root, and so does a
worktree of an unconfigured repo. A worktree that holds only
`.jira-workflow.local.json` resolves to the main checkout, which drops that
local file.

`hierarchy` prints the resolved `hierarchy` settings as one JSON object. The
object holds the anchor type, the required sections, the hard signals, the
priority order, and the intake types. The shared file alone supplies them, so
every teammate gets the same alignment result. A value there replaces its
default key by key, and a type listed in `required_sections` replaces that
type's default whole. A `null` value counts as unset. A value of the wrong type,
or a section key that the check does not know, exits 2 and names the key.

A `hierarchy` key in the local file draws one warning on stderr and has no
other effect. The merged config carries the shared `hierarchy` block and drops
the local one. An unreadable local file does not stop `hierarchy`, which never
needs it. The plain read still exits 2 for that file, so `jw-align.sh check` can
succeed where another skill fails.

`mirror` prints the resolved mirror settings as one JSON object with four keys: `max_age_hours`, `similar_threshold`, `superseded_after_days`, and `superseded_threshold`. The merged config supplies them, and a value in the local file wins by key, because each person owns a mirror. A default fills each gap, and a `null` value counts as unset. An unknown key is ignored. A value of the wrong type exits 2 and names the file and the key. The mod runs this command. A skill never needs it.

This is not `hooks/scripts/load-config.sh`. That one reads project-wide
settings from the shared file only, so a developer's local file cannot weaken
a team-wide quality gate. Hooks use it; skills use `jw-config.sh`.

## `jw-cache.sh` — cached Jira metadata

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" transition get WEB Story Backlog "In Progress"
bash "${JW_ROOT}/scripts/jw-cache.sh" transition put WEB Story Backlog "In Progress" 31
bash "${JW_ROOT}/scripts/jw-cache.sh" points-field get WEB Story
bash "${JW_ROOT}/scripts/jw-cache.sh" points-field put WEB Story '{"field_id":"customfield_10016","field_name":"Story Points","type":"number"}'
bash "${JW_ROOT}/scripts/jw-cache.sh" sprint-field get WEB
bash "${JW_ROOT}/scripts/jw-cache.sh" sprint-field put WEB '{"field_id":"customfield_10020","field_name":"Sprint"}'
bash "${JW_ROOT}/scripts/jw-cache.sh" field get WEB Story epic_link
bash "${JW_ROOT}/scripts/jw-cache.sh" field put WEB Story epic_link '{"field_id":"customfield_10014"}'
bash "${JW_ROOT}/scripts/jw-cache.sh" field ids WEB
bash "${JW_ROOT}/scripts/jw-cache.sh" sprints get PROJ
bash "${JW_ROOT}/scripts/jw-cache.sh" sprints active PROJ
bash "${JW_ROOT}/scripts/jw-cache.sh" issue get PROJ-1007
bash "${JW_ROOT}/scripts/jw-cache.sh" issue set-status PROJ-1007 Done
bash "${JW_ROOT}/scripts/jw-cache.sh" issue set-parent PROJ-1007 PROJ-997
bash "${JW_ROOT}/scripts/jw-cache.sh" issue set-child-status PROJ-997 PROJ-1007 Done
bash "${JW_ROOT}/scripts/jw-cache.sh" forget field WEB Story points
bash "${JW_ROOT}/scripts/jw-cache.sh" cloud-id get
```

`transition` and `points-field` take the project first, then the issue type,
because Jira scopes workflows and fields per project. The issue key's prefix is
its project (`API-42` → `API`).

`sprint-field` takes the **project alone**. Jira scopes the sprint field to
a board, not to an issue type. Passing an issue type is a usage error, not a
miss.

- **Exit 0:** stdout is the cached value. `points-field get` prints the whole
  field object as compact JSON; read `field_id`, `type`, and `values` from it.
- **Exit 1:** cache miss, empty stdout. Fall back to the live Jira call.
  A miss means **unknown**, not **absent**. `transition put` writes one
  `<to>` per call, so the targets recorded for a from-status are only as
  complete as what earlier runs wrote. Never read a missing key as proof
  that the workflow has no such transition. Only the live transition list
  can establish that.
- **Exit 2:** usage error — a wrong argument count, not a miss.

### The field role registry

`field` records **which Jira field plays which role** in a project. A role is
what the field is for: `points`, `sprint`, `epic_link`. Those three are the
whole list. An unknown role is a usage error. A typo would otherwise write an
entry nothing reads, and the caller would rediscover on every run with no
symptom to notice.

Do not cache Jira field *definitions*. They are site-global:
`customfield_10014` means one thing across the whole instance. What varies per
project is the role mapping, and that is what this holds.

`points-field` and `sprint-field` are aliases for the `points` and `sprint`
roles. Either spelling works.

Keys run project, then issue type, then role. Jira can scope a role to the
project instead of the issue type. That role uses the type key `*`, and `get`
falls through to `*` when the exact type has no entry. `sprint` is
project-scoped, so writing it under a real issue type is a usage error. Filed
under `Story`, it would resolve for stories and miss every other type.

**Record an absence.** When discovery establishes that a project has no field
for a role, write the absence:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" field put WEB Story epic_link '{"field_id":null}'
```

`get` then prints `{"field_id":null}` and exits **0**. That is a hit. Read
`field_id`, find null, and skip the criterion. Do not rediscover.

Lazy discovery cannot converge without this. A project with no epic-link field
has nothing to write, so a plain miss sends the next run back through the
`fields: ["*all"]` fetch, forever. Only the absence marker remembers that a
lookup already ran and found "none".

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
bash "${JW_ROOT}/scripts/jw-cache.sh" forget field WEB Story points
bash "${JW_ROOT}/scripts/jw-cache.sh" forget transition WEB Story
bash "${JW_ROOT}/scripts/jw-cache.sh" forget transition WEB
bash "${JW_ROOT}/scripts/jw-cache.sh" forget sprints PROJ
bash "${JW_ROOT}/scripts/jw-cache.sh" forget issue-types PROJ
```

Invalidation is explicit. No TTL applies, because a field id almost never
changes and a schedule would re-fetch to find the same answer.

Call `forget` when Jira contradicts the cache: a write rejects a cached field
id, or a transition id is no longer valid. Rediscover, then `put`. That is the
only case the cache cannot detect on its own.

`forget transition` with no issue type drops the whole project.

### `issue-types` — the issue types of a project

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" issue-types get PROJ
bash "${JW_ROOT}/scripts/jw-cache.sh" issue-types get PROJ --json
bash "${JW_ROOT}/scripts/jw-cache.sh" issue-types put PROJ '[{"id":"10075","name":"Story","subtask":false,"hierarchyLevel":0}]'
bash "${JW_ROOT}/scripts/jw-cache.sh" forget issue-types PROJ
```

Every Jira site names its own issue types, so a project can lack `Story`,
`Task`, or `Bug`. This section holds the types that one project has. The mod
fills it from `listJiraProjectIssueTypesMetadata` (V1: `getJiraProjectIssueTypesMetadata`), and the `createJiraIssue`
guard reads it.

`get` prints one type name per line. `get --json` prints the stored array as
compact JSON. Each entry keeps `id`, `name`, `subtask`, and `hierarchyLevel`.
Pass `--site <cloud-id>` to get, put or forget a specific site's entry.
The hosts store the array and fetch time under `site_project_types[site][project]`.
A command without `--site` uses the cached default site, or the legacy
`project_types[project]` entry when the site is unknown.

`put` replaces the whole list. It never merges, because one Jira reply is one
consistent list, and a merge could keep a type that the project dropped. `put`
exits 2, and writes nothing, for a value that is not an array, for an empty
array, and for an entry without a `name`.

The config key `issue_types` holds per-type workflow settings.

### `issue` — the parent-chain cache

`issue` holds one snapshot per issue key. With it, jira-done's parent-chain
walk does not re-fetch the whole ancestor chain, or re-run the same JQL, on
every close. A snapshot holds `parent` (a key, or `null` for a root issue with
no epic) and `status`. It also holds a `children` map of child key to last-known
status.

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" issue get PROJ-1007
bash "${JW_ROOT}/scripts/jw-cache.sh" issue put PROJ-1007 '{"parent":"PROJ-997","status":"In Progress","children":{}}'
bash "${JW_ROOT}/scripts/jw-cache.sh" issue set-status PROJ-1007 Done
bash "${JW_ROOT}/scripts/jw-cache.sh" issue set-parent PROJ-997 null
bash "${JW_ROOT}/scripts/jw-cache.sh" issue set-child-status PROJ-997 PROJ-1007 Done
bash "${JW_ROOT}/scripts/jw-cache.sh" forget issue PROJ-1007
```

Every write here is a targeted patch, not a put-the-whole-record
read-modify-write. Invalidation happens on write, not on a schedule. A
transition writes the new status the moment it happens, so the parent walk
never reads a status staler than its own last write. `set-parent` accepts
the literal string `null` and records it as a hit, as `field put
... '{"field_id":null}'` does. A root issue's missing parent is a resolved
fact, not a gap to keep rediscovering.

`get` returns the whole record as compact JSON. It exits 1 when no write has
ever created the key. A `set-status` write alone (no `set-parent` yet) is still
a hit. Read it, find no `parent` key, and resolve the parent live, as
for any other missing field.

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
bash "${JW_ROOT}/scripts/jw-config.sh" points-scale Story PROJ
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

No connector operation takes a REST path, and the V1 connector has no board
or sprint operation. Read the sprint field id off an issue instead. On a `sprint-field get` miss:

1. Call `searchJiraIssuesUsingJql` with `maxResults: 1` and
   `project = {project} AND (sprint in openSprints() OR sprint in closedSprints())`.
   This finds an issue that has been in a sprint.
2. Call `getJiraIssue` on that key with `fields: ["*all"]`. The filter is
   required. With `fields` absent, Jira returns a fixed default set that
   holds no custom field. The response then has no sprint array, and the scan
   below has nothing to match. See "Fetching Custom Fields" in
   `references/conventions.md`. Find the field whose value is an array of
   objects. Each object carries both `boardId`
   and `state` (`active`, `closed`, or `future`). No other field on a Jira
   issue has this shape. Match the shape, not a field id.
   `customfield_10020` is common, but not universal. On the V2 connector the
   field sits under `fields.customFields`, keyed by its label, and its id is the
   `id` of that entry (see `references/atlassian-connector.md`).
3. Record the field. The two calls above then cost nothing per run:

   ```bash
   bash "${JW_ROOT}/scripts/jw-cache.sh" sprint-field put <project> '{"field_id":"...","field_name":"Sprint"}'
   ```

Each entry in the array is a full sprint object: `id`, `name`, `state`,
`boardId`, `goal`, `startDate`, `endDate`, and `completeDate` once closed.
The lookup needs no board call. The active sprint is the entry with
`state == "active"`. The array is also the issue's sprint history. Always
filter on `state`. Never take the first or last element, because a
carried-over issue holds several entries.

If step 1 returns no issue, the project has never had a sprint. Say so. Do
not report a cache problem. A project with no board is a valid setup.

### Resolving the active sprint

Use this wherever a skill needs the active sprint. Do not write the JQL inline.

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" sprints active <project>
```

**Exit 0:** stdout is the active sprint object. Read `id` and `name` from it.
Make no Jira call.

**Exit 1:** resolve it live, then record it.

1. Query with `searchJiraIssuesUsingJql`, bounded:

   ```jql
   project = {project} AND sprint in openSprints() ORDER BY created DESC
   ```

   Pass `maxResults: 1` and the resolved sprint field id in `fields`.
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
   bash "${JW_ROOT}/scripts/jw-cache.sh" sprints put <project> '<the sprint array>'
   ```

   Store the array as Jira returned it. Future sprints come along at no cost.

   `put` takes the array, not one sprint. `sprints active` prints a single
   object. `put` accepts that object as a one-entry history, but the array is
   the right input, because it carries the closed and future entries too. Each
   `put` replaces the project's entry. One Jira response agrees with itself about
   which sprint is active. That agreement makes a cached `state` worth trusting.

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
lookup resolves a miss, call `put` to record it. `put` merges into the
existing file, creates it when absent, and refreshes `cached_at`. To record
several transitions at once, loop `put`.

A missing or unusable cache file reads as a miss rather than an error. A blank
file, invalid JSON, and JSON that is not one object all count as unusable, and
the next `put` replaces the file. The cache is a performance layer, so every
caller keeps its live-Jira fallback.

Each `put` holds a lock directory, `.jira-workflow.cache.json.lock`, across its
read and write, so two sessions that share a checkout do not lose a key. The
lock never blocks long: a writer reclaims the lock of a dead holder at once,
and takes over any lock that outlives 10 seconds.

## `jw-resolve.sh` — the bundled type resolution

```bash
bash "${JW_ROOT}/scripts/jw-resolve.sh" WEB Story
bash "${JW_ROOT}/scripts/jw-resolve.sh" WEB Epic --no-sprint --no-epic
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

`points_scale` always resolves, because the ladder in `jw-config.sh` ends in a
built-in default. It is always a string. Each of the other three is either an
object (a real field id, or a confirmed absence like `{"field_id":null}`) or
a bare JSON `null`. Read a bare `null` as **unresolved**, not as "this
project has none". Then follow the discovery procedure in "Fetching Custom
Fields" (`references/conventions.md`) and record what you find with
`jw-cache.sh`, as for any other cache miss.

`--no-sprint` and `--no-epic` skip resolving that field. Pass them when the
run has no sprint step, or when the epic criterion is off for this issue type.
A skill already makes the same skip before it calls `jw-cache.sh` directly.
A skipped field still returns its key, as a bare `null`, so a caller can
destructure the object the same way whatever flags it passed.

## `jw-dor.sh` — the Definition of Ready check

```bash
bash "${JW_ROOT}/scripts/jw-dor.sh" fields PROJ
bash "${JW_ROOT}/scripts/jw-dor.sh" check <<'JSON'
{"key":"PROJ-1234","fields":{"summary":"...","description":"...","assignee":null,
 "status":{"name":"Backlog"},"issuetype":{"name":"Story","hierarchyLevel":0},
 "customfield_10016":3,"parent":null}}
JSON
bash "${JW_ROOT}/scripts/jw-dor.sh" check --fetched all issue.json
bash "${JW_ROOT}/scripts/jw-dor.sh" check --omitted-is-unset issue.json
bash "${JW_ROOT}/scripts/jw-dor.sh" check --accept acceptance_criteria issue.json
```

The DoR check is a set of rules, so a script runs it and needs no model call.
`check` takes one issue and prints a gap report. It resolves the scale,
the stance, `require_epic_link`, and the cached field ids itself, from the
project in the issue key and the issue type. It never writes the cache.

**`fields <project>`** prints the JSON array to pass as `fields` to
`getJiraIssue`. The array holds `summary`, `description`, `status`,
`issuetype`, `assignee`, `parent`, and every field id the cache holds for the
project. On a cold cache it prints `["*all"]`, and the caller runs
`check --fetched all` on that fetch. Pass `responseContentFormat: "markdown"`
too, so the description arrives as a plain string. The script also reads an
ADF object.

**`check`** reads `{"key": ..., "fields": {...}}` from the file argument, or
from stdin. It also takes the `getJiraIssue` response as returned,
`{"issues":{"nodes":[issue]}}`, and reads the first node. The response carries
avatar URLs and status links. Write only what the check reads: the fields
listed above, with `assignee` set to `null` when the issue has none. The
`accountId` alone is enough for a set assignee.

**`--omitted-is-unset`** is for the V2 connector, which omits a requested field that has no value
and files a custom field under `fields.customFields`, by label, as `{id, value}`. The script lifts
each `customFields` entry to `fields.<id>`. With the flag, a points or epic field that the cache
names and the issue lacks counts as unset, and the report holds a gap. Without it, such a field
stays not evaluable. A caller on the V2 connector always passes the flag, because it always
requests the fields that `fields <project>` printed.

A missing `fields` key is not the same as a key that is `null`. The V1 connector returns a
requested field that is empty as an explicit `null`, so a missing key means the
caller did not ask for it. The script reads a missing `description` or
`assignee` as empty, and a missing points or epic field as not evaluable. It
exits 2 when the input is not an issue object, has no project-prefixed `key`,
or has no `fields.issuetype.name`.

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
and adds a note, so the counts stay its own arithmetic. The script accepts only
that criterion, and only on a non-empty description.

Story points and the epic link skip, and drop out of `total_criteria`, when:

- the issue is epic-tier: `issuetype.hierarchyLevel` above 0, or the name
  `Epic` when `hierarchyLevel` is absent;
- `points_scale` is `none` (points), or `require_epic_link` is `false` (epic);
- the cache records no field for the role (`{"field_id":null}`);
- the cached field is absent from the issue object (the caller did not
  request it);
- a numeric scale meets an option field, or `tshirt` meets a numeric field.
  This holds whether the field came from the cache or from the fallback scan.
  The script converts nothing. A person must resolve this config mismatch. The
  same issue must get the same verdict before and after the cache records the
  field.

Each skip adds an entry to `skipped_criteria` with its reason. Dependencies is
the sixth DoR criterion. The script does not evaluate it, because it needs
cross-issue lookups. Verify it by hand.

**The report** keeps the shape that `jira-start`, `jira-quality`, and
`jira-work` read. That shape holds `issue_key`, `summary`, `overall` (`PASS`,
`WARN`, or `FAIL`), `agile_stance`, `gaps[]` (`criterion`, `severity`,
`message`, `fixable`, `fix_hint`), `ready_count`, `total_criteria`,
`skipped_criteria[]`, and `notes[]`. It adds `issue_type`, `resolved`, `needs_full_fetch`, and
`discovered`. `resolved` is the `jw-resolve.sh` object for the issue's type. A
fix flow reads the scale and the points field from it, so it makes no second
call. The stance does not change the report: the calling skill decides what
blocks.

**Exit 3 means refetch.** A named `fields` list holds no custom field the
cache did not name. Sometimes the cache has no field for a role and the issue
carries no candidate for it. The script then cannot tell a missing field from
an empty one. It prints a partial report with `needs_full_fetch: true` and
`overall: null`, and exits 3. Fetch the issue again with `fields: ["*all"]`,
then run `check --fetched all`. Never read gaps from a partial report.

**`discovered`** lists a field the fallback scan found when the cache missed:
`points` as `{"field_id":...,"type":"number"}` and `epic_link` as
`{"field_id":...}`. The report does not list a points value in an option
field, because writing a size back needs the option list. It adds a note to run
`jira-setup` instead. Record each with `jw-cache.sh points-field put` or `field
put ... epic_link`, so the next run hits the cache.

The script records nothing itself. It also never records an absence. A scan
that finds no field on one issue does not prove the project has none: a
team-managed orphan Story carries neither `parent` nor `customfield_10014`.

A config the skills cannot read exits 2 and prints no report, the same as
`jw-config.sh`.

`jira-groom` keeps its own inline rubric. Handing 100 issues to the script
costs more output than checking them in context. The rubric above is the
definition, and `jira-groom` follows it.

## `jw-align.sh` — the hierarchy alignment check

```bash
bash "${JW_ROOT}/scripts/jw-align.sh" prepare --types types.json \
  --pile page-1.json --pile page-2.json --ancestors anc-1.json > input.json
bash "${JW_ROOT}/scripts/jw-align.sh" check --today 2026-11-04 input.json > check.json
bash "${JW_ROOT}/scripts/jw-align.sh" merge \
  --expect total=120 --expect no_parent=9 --expect priority:High=4 \
  check.json
```

The alignment check is a set of rules, so a script runs it and needs no model
call. The skill fetches the data and saves each answer as a file. `prepare` joins
the files into the input of `check`. The script makes no Jira call and never
writes the cache. Its report is a pure function of the input, the
`hierarchy` settings from `jw-config.sh hierarchy`, and `--today`. Every
teammate who runs it on the same Jira state gets the same bytes.

The script never judges whether an issue fits its container. That judgment
belongs to the skill and stays out of the report.

The check applies only where the site defines a type above the Epic level.
`meta.applies` is `false` when it does not. `jira-align` then says so and stops.
The wired skills print nothing about alignment and carry on. The recipe in
`alignment-fetch.md` says how each caller ends early.

### `prepare`

`prepare --types FILE --pile FILE... [--ancestors FILE]...` reads saved Jira
responses and prints the input of `check`. A large answer lands in a file, and
the model must not copy it by hand, so the command reads the file.

- `--types FILE` holds the issue types. It is required and takes one file. The
  content passes through as given.
- `--pile FILE` holds one page of the pile. It is required, and it repeats for
  each page.
- `--ancestors FILE` holds one page of the ancestors. It repeats for each page.
  Without it, `ancestors` is `[]`.

A page is a whole search response, a `{"nodes": [...]}` object, or an array of
issues. A page that is a wrapped response gets a default for each key that Jira
left out because the field was null or empty. A key that is present keeps its
value. `status`, `issuetype`, and `updated` never get a default.

| Entry      | Keys that get a default when absent                                                       |
| ---------- | ----------------------------------------------------------------------------------------- |
| Pile issue | `parent`, `duedate`, and `priority` become `null`. `labels` and `issuelinks` become `[]`. |
| Ancestor   | `parent`, `duedate`, `priority`, and `description` become `null`.                         |

A bare array is the caller's own projection, so it gets no default. A forgotten
key in it still exits 2 in `check`. An entry that is not an issue passes through,
and `check` rejects it.

A key on two pages counts once, and the first page wins. A page repeats an issue
that changed while the pages loaded. A missed issue still shows in
`merge --expect total=N`.

`prepare` exits 2 for an unknown flag, a missing `--types` or `--pile`, and
`--types` given twice. The same code covers a file that cannot be read, is empty,
or is not JSON, and a page that holds no issue list. It makes no Jira call and
reads no settings, and the same files give the same bytes.

### `check`

`check [--today YYYY-MM-DD] [FILE]` reads one JSON object from FILE, or from
stdin when FILE is absent or `-`. `--today` pins the date for the overdue and
due-soon rules. It must be a calendar date, so `2026-02-30` exits 2. The default
is the system date. Tests always pass it.

The object holds three keys:

- `issues`: the pile, as an array of `{key, fields}`.
- `ancestors`: every container above the pile, with `description`, `updated`,
  and `duedate` added.
- `types`: the project's issue types from `listJiraProjectIssueTypesMetadata` (V1: `getJiraProjectIssueTypesMetadata`),
  each with `name` and `hierarchyLevel`.

Each key takes an array, a `{"nodes": [...]}` object, or a whole search
response, `{"issues": {"nodes": [...]}}`. `types` also takes the metadata
response, `{"issueTypes": [...]}`. The nested `parent` object does not carry a
description or the next parent, so the skill fetches ancestors one level at a
time.

A required key must be present. Its value may be `null`, or `[]` for `labels`
and `issuelinks`. A missing key exits 2 and names the issue and the key. A
dropped field would otherwise lose a verdict, a flag, or a hard signal in
silence.

A value of the wrong type exits 2 for the same reason. `labels` and
`issuelinks` take an array, `status` and `issuetype` take an object, `priority`
takes an object or a name, and `duedate` takes a string. A flattened value, such
as a bare status name, is therefore an error and not an open issue.

Jira returns most empty fields that the skill requested as an explicit `null`,
but Jira Cloud leaves out `fields.parent` when an issue has none. `prepare` fills
that key for a saved response. A caller that writes its own projection writes
every required key itself, with `null` where Jira returns nothing.

| Entry                              | Required keys                                                                    |
| ---------------------------------- | -------------------------------------------------------------------------------- |
| Pile issue                         | `status`, `issuetype`, `priority`, `labels`, `parent`, `duedate`, `issuelinks`   |
| Ancestor                           | `status`, `issuetype`, `priority`, `parent`, `duedate`, `description`, `updated` |
| Nested parent from another project | `issuetype`, `status`, `priority`                                                |

`summary` and `assignee` only display, so they are optional. A nested parent is
`{key, fields: {...}}`, or the same fields flat beside `key`. A parent in the
same project needs only its `key`, because its own entry carries the data.

An issue type resolves its level from `hierarchyLevel` on the type, then from
`types` by name, then from the name Epic. When none works, the run exits 2 and
names the key and the type. A status with an unknown category reads as open.

**Every container parent needs an `ancestors` entry**, even when `issues` holds
it too. A container is an Epic or any type above it. Only an `ancestors` entry
carries a description, so `check` exits 3 and names a container that only
`issues` holds. The parent of a Sub-task is not a container. `issues` may hold
it, and it gets no card.

Under chunking, the chunk of a Sub-task may not hold its parent. Put the parent
in `ancestors` too, or expect one `missing_ancestors` retry.

When `issues` and `ancestors` both hold a key, the two entries must agree on the
status category, the type, the priority, and the parent. A difference exits 3,
because two fetches saw two states of one issue.

**The report** is one JSON object with five parts.

- `meta`: `today`, `applies`, `anchor_type` (the configured name or `null`),
  `anchor_level`, and `hierarchy` (the resolved settings).
- `issues[]` holds each input issue exactly once. An entry holds `key`,
  `summary`, `issue_type`, `priority`, `parent` (a key or `null`), `chain`,
  `chain_top_level`, `verdict`, `flags`, `hard_signals`, `sort_key`, and
  `order`.
- `cards{}`, one entry per container in some chain.
- `summary`: `count_in`, `verdicts` (all seven names, with zeros), and `flags`
  (all seven names, with the count of issues that carry each).
- `warnings[]`: strings.

`chain[]` lists the ancestors nearest first. Each entry has `key`, `summary`,
`type`, `level`, `status_category`, and `priority`. A parent in another
project ends the chain. Its entry reads from the nested parent object and adds
`external: true`. `chain_top_level` is the level of the last entry. It is
`null` when the chain is empty, because an issue with no parent has no chain
top.

**Verdicts.** Each issue gets one verdict. The first rule that matches wins.

| Verdict    | Rule                                                                   |
| ---------- | ---------------------------------------------------------------------- |
| `intake`   | The type is in `intake_types`. Intake work never needs a parent.       |
| `anchor`   | The issue sits at or above the anchor level. It tops its own chain.    |
| `orphan`   | The issue has no parent.                                               |
| `external` | The first parent is in another project.                                |
| `stale`    | An ancestor is Done and the issue is not. An external ancestor counts. |
| `partial`  | The chain stops below the anchor level.                                |
| `aligned`  | None of the above.                                                     |

The anchor level comes from `hierarchy.anchor_type`, a type name that the script
resolves through `types`. When it is unset, the anchor level is the highest level
in `types`. A name that no type carries exits 2. When more than half the pile is
`partial`, `warnings` holds one line. It names the types where those chains end,
with the count of issues for each and most chains first. A tie goes to the higher
level. The line tells the reader to set `hierarchy.anchor_type` to one of them.

**Flags** carry the secondary facts. A flag adds information. It never changes a
verdict or an order, and it never removes an issue from a list. Each entry is
`{flag, keys}`, sorted by flag name, and `keys` lists the ancestors that the flag
concerns, nearest first.

| Flag                             | Fires when                                                                 |
| -------------------------------- | -------------------------------------------------------------------------- |
| `ancestor_not_started`           | The issue is In Progress and an ancestor is To Do. An external one counts. |
| `ancestor_card_incomplete`       | A container lacks text for a required section.                             |
| `ancestor_has_out_of_scope_text` | A container's out-of-scope section holds text.                             |
| `ancestor_overdue`               | An open container has a `duedate` before today. Today is not overdue.      |
| `chain_leaves_project`           | The chain ends at a parent in another project. `keys` holds that parent.   |
| `skips_level`                    | A parent sits more than one level above its child.                         |
| `fit_reviewed`                   | The issue has the label `fit-ok-<key>`, and `<key>` is its first parent.   |

**Cards.** A card holds `type`, `level`, `status`, `status_category`,
`priority`, `updated`, and `duedate`. It also holds `sections`, a map from
section key to verbatim text. `missing` lists the required section keys that
have no text, in the order `purpose`, `kpis`, `in_scope`, `out_of_scope`,
`decisions`, `ends_when`. The headings that fill each key are in
`references/hierarchy.md`. Required sections come from
`hierarchy.required_sections` by type name, then from the `"*"` entry.

A heading, a bold line, or a plain line is a label only when it owns its whole
line. A section ends at the next markdown heading or the next alias line. A
heading that the table does not list ends the section and starts a block that
the card drops.

Two sections with one key join in document order with a newline. The text stays
verbatim, with the outer blank lines removed. A section with no text is
missing. A description may be a string, an ADF object, or `null`.

**Hard signals.** `hard_signals` lists strings in a fixed order:
`priority:<name>`, `type:<name>`, one date signal, then `blocks:<key>` for each
open issue that this one blocks. The date signal is `overdue:<date>` before
today, or `due_soon:<date>` from today to the end of the `due_soon_days`
window. An issue with a hard signal sorts before every issue without one.

**Order.** `sort_key` is a string of six parts. The first two are whether the
issue has a hard signal and the verdict group. The next three are the priority
and the status of the chain top, then the soonest open container date. The last
is the issue's own priority. The string depends on one issue and the settings
only.

`order` is the dense rank of `sort_key` in the report. Issues with equal keys
share one number. The issue key only fixes the print order of ties. A reader
must not take the order of issue keys as importance. Priority is flat on many
sites, so ties are common. Say so in the output.

### `merge`

`merge [--expect NAME=COUNT]... REPORT_FILE...` reads the output of one or more
`check` runs and prints the report that `check` would print for the whole pile.
It unions the issues and cards by key, ranks the union again, and recomputes the
summary and the warning. An issue in two chunks counts once.

The recipe runs `check` once over the whole pile, because `prepare` builds the
input from files and no hand copy limits its size. `merge` then verifies the
counts. A caller that splits a pile gives every `check` run the same
`ancestors`, `types`, and `--today`. The reports must agree on `meta`, or
`merge` exits 2 and names the field. One `--today` value for every run means
that a run that crosses midnight cannot split the reports.

`--expect` takes a count that the server gave, so Jira counts and the model does
not. `NAME` is `total`, `no_parent` (issues with no parent), or
`priority:<name>`. The skill runs a count query (`searchResultMode: "count"`) on
the pile query for `total`. It runs the same query plus
`parent is EMPTY` for `no_parent`, and one query for each hard-signal priority.

`merge` counts the same things across the reports. A mismatch exits 3 and names
each count that differs. This catches a dropped issue, a dropped `parent`, and a
changed hard-signal priority. It does not catch a swap such as Medium to Low,
because that swap cannot hide work.

### Exit codes

- `0`: the script printed a report.
- `2`: a usage error, or input that the script cannot read. This code also covers
  a missing or wrong-typed required key, an unresolvable level, and a parent
  cycle. The same code covers a duplicate key in `issues` or `ancestors`, invalid
  settings, reports that cannot merge, and a file that `prepare` cannot use.
- `3`: a retryable failure. Stdout holds `{"error": <name>, ...}` and stderr
  holds one line. The name is one of four.

| Error                | Command          | Meaning                                                                                                                                                                                                                                       |
| -------------------- | ---------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `missing_ancestors`  | `check`          | `keys` lists each parent that no input holds, and each container that only `issues` holds.                                                                                                                                                    |
| `conflicting_issues` | `check`, `merge` | `keys` lists keys that two inputs describe differently. In `merge` these are two reports, and `order` alone does not count. In `check` they are an issue and its `ancestors` entry that differ on status category, type, priority, or parent. |
| `conflicting_cards`  | `merge`          | `keys` lists cards that two reports describe differently.                                                                                                                                                                                     |
| `expect_mismatch`    | `merge`          | `mismatches` lists each wrong count as `name`, `expected`, and `actual`.                                                                                                                                                                      |

After `missing_ancestors`, fetch the named keys into one more ancestors page and
run `prepare`, `check`, and `merge` again once. After any other exit 3, fetch the
whole pile again and run all three again. A second failure stops the run with a
message.

### Known limits

- Placeholder text counts as section text. An author who leaves the bracketed
  placeholder of a template in place has written text, so the card does not
  list that section as missing.
- Label-like lines inside a fenced code block still count as labels and as
  section boundaries. A description that shows a template inside a fence
  therefore changes its own sections.
- A section label must own its line. `Out of scope: text` on one line does not
  count.

## `jw-rank.sh` — rank a container's descendants

```text
jw-rank.sh check [--today YYYY-MM-DD] [--dor FILE] [FILE]
```

`check` reads one JSON object from the file or stdin. It uses the shared hierarchy settings.
The date defaults to the current date. Pass the same date to both runs in [container triage](container-triage.md).

- `root` holds the container key.
- `issues` holds the descendants in Jira rank order within each fetched level.
- `ancestors` holds the containers above the root. Use an empty array when the chain ends at the root.
- `types` holds an array of types or an object with an `issueTypes` array. Each type has a `name` and `hierarchyLevel`.

Each issue and ancestor has a `key` and a `fields` object.
The ranker reads `summary`, `issuetype`, `status`, `priority`, `parent`, `duedate`, `issuelinks`, and `assignee`.
It can read the root's priority from a direct child's `fields.parent.fields.priority`.
The optional `--dor` file maps issue keys to `pass` or `fail:<criterion>`.
A missing key stays `unchecked` and keeps its rank eligibility.

The script prints one JSON object. `meta` holds the root, date, settings, caps, and counts of Epics and open leaves.
`epics` holds ranked child containers with their effective priority, ready and blocked counts, and cross-Epic dependencies.
`groups` holds the `start_now`, `next_wave`, `not_ready`, and `in_flight` arrays.
Each leaf carries its Epic, effective priority, priority source, flags, and DoR result.
Group-specific fields identify blockers (`after`), the `reason`, or the `assignee`.

Exit 0 means the script printed the report, including a report for an empty container.
Exit 2 means invalid arguments, input, date, DoR map, or settings. The script makes no Jira or model calls.

## `jw-review.sh` — the hierarchy review

```bash
bash "${JW_ROOT}/scripts/jw-review.sh" queries --types types.json --project PROJ
bash "${JW_ROOT}/scripts/jw-review.sh" pages 120
bash "${JW_ROOT}/scripts/jw-review.sh" paginate --state containers.state --expect-count 120 page-1.json
bash "${JW_ROOT}/scripts/jw-review.sh" prepare --types types.json \
  --containers c-1.json --children k-1.json --recent-closed r-1.json > prepared.json
bash "${JW_ROOT}/scripts/jw-review.sh" check --today 2026-11-06 \
  --expect containers=120 --expect children=900 --expect recent_closed=40 --expect probe=12 \
  prepared.json > report.json
bash "${JW_ROOT}/scripts/jw-review.sh" digest report.json
bash "${JW_ROOT}/scripts/jw-review.sh" plan --report report.json --proposals proposals.json --format md
```

The review finds the containers that need a decision. Some can close, some are empty, some have no
parent, and some grew too large. Its rules need no model call, so scripts run them. The `review_fetch` tool of the mod fetches and saves the Jira data. The `jira-hierarchy-review`
skill reads `digest` and adds judgment. No script makes a Jira call or writes the cache. Each report
is a pure function of the saved data, the `hierarchy` settings from `jw-config.sh hierarchy`, and
`--today`. Every teammate who runs it on the same Jira state gets the same bytes. All printed JSON is
compact, with sorted keys.

No cap drops an item or cuts a text. Every loop has a bound that comes from the data, and every stop
is loud.

### `queries`

`queries --types FILE [--project KEY]` prints the fetch plan as JSON lines. The queries are
`containers`, `children`, and `recent-closed`. Each has a `count` line and a `pages` line, in that
order, because the count sets the page bound. A line holds `name`, `kind`, `tool`, `jql`, `fields`,
`maxResults`, and `save`. A `pages` line has `{page}` in `save`, for the caller to replace. With no
type above the Epic level, the command prints `{"applies":false}` and nothing else.

`queries --probe-from FILE` reads the output of `prepare`. It selects the open containers that have no
open child, in key order, 100 to a query, and prints their `probe-1`, `probe-2`, and later lines. A
probe asks for every child of those containers, in any project and any status. `check` counts an open
probe record as an open child, so work in another project stops a false `ready-to-close`. The command
prints nothing when no container qualifies.

### `pages`

`pages COUNT` prints `ceil(COUNT / 50) + 2`, the number of pages that a query of COUNT issues may
take. A fetch that needs more has not ended.

### `paginate`

`paginate --state FILE [--expect-count N] PAGE_FILE` reads one saved page and keeps the paging state in
FILE. It prints `{done, cursor, pages, bound}`. The cursor is the `endCursor` that the next call takes
as `nextPageToken`. A fetch that does not end stops here with exit 3. Stdout holds `{"error": NAME, ...}`
and stderr holds one line that names the state file:

| Error           | Meaning                                                                     |
| --------------- | --------------------------------------------------------------------------- |
| `cursor_repeat` | The cursor that the page offers came back from an earlier page.             |
| `no_new_keys`   | The page adds no new issue key and promises another page.                   |
| `page_bound`    | The page count passes the bound, `ceil(N / 50) + 2`, from `--expect-count`. |

### `prepare`

`prepare --types FILE --containers FILE... --children FILE... [--recent-closed FILE...] [--probe FILE...]`
joins the saved pages into the input of `check`. A page is a search response, a `nodes` object, or an
array of issues. A wrapped page gets a default for each key that Jira left out, and the defaults follow
the fields of each query. A bare array gets none. A key on two pages counts once, and the first page
wins. A file that is missing, empty, or not JSON exits 2.

### `check`

`check [--today YYYY-MM-DD] [--expect NAME=N]... [FILE]` runs the rules. NAME is `containers`,
`children`, `recent_closed`, or `probe`. A count that differs from the records held exits 2, and the
message names every query that differs. The report has these keys:

- `meta`: `applies`, `today`, `project`, `levels`, `input` (the record counts), and `expected`.
  With no type above the Epic level, `meta` is the only key.
- `counts`: `by_code`, `by_type`, and `dismissed`.
- `findings`: `code`, `level`, `key`, `type`, `status`, `summary`, and `detail` when a rule needs it.
- `orphans`: open issues with no parent, apart from the `intake_types`.
- `candidates`: `key` and the whole `description` of each `ready-to-close` container and each catch-all.
- `catch_alls`: the marked containers, with their open child counts.
- `hints`: unmarked containers whose title holds a `catch_all_hints` word.
- `containers`: every open container, with its level, parent, last update, and open child keys.
- `children`: every open child, with its type and parent.

The finding codes, with the `act` codes first: `ready-to-close`, `empty-container`,
`open-under-closed`, `missing-section`, `no-parent`, `stale`, `long-running`, `too-large`, and
`catch-all-large`. A marked catch-all skips the rules for delivery containers. A label
`review-ok-<code>` on the issue that a finding names removes that finding.

### `digest`

`digest REPORT` prints the text that the skill reads, in seven sections: `== act`, `== notice`,
`== orphans`, `== no-parent`, `== catch-all-hints`, `== candidate-text`, and `== containers`. Each item
of the report appears once, and no summary or description is cut. The size goes to stderr.

### `plan`

`plan --report FILE --proposals FILE [--format json|md]` checks the proposals against the report and
the closed action vocabulary, sorts them, and gives them the ids `P1` to `Pn`. It prints `plan_version`,
`vocab`, `project`, `today`, `counts`, `findings`, `proposals`, and `uncovered_act`. The `act` findings
that no proposal answers stay in `uncovered_act`. A proposal answers a finding through its evidence
keys and its optional `covers` list of finding codes. The list is required when an evidence key has
more than one `act` finding. The kind `none` is the explicit "no action" proposal, with no actions
and a reason in its rationale. A proposal that the report or the vocabulary does not support exits 2
with its title in the message.

### Exit codes

- `0`: the command printed its output.
- `2`: a usage error, or input that cannot be read. The same code covers a missing or wrong-typed
  required key, an unresolvable level, and a duplicate key. It also covers a count that differs
  from the records held, invalid settings, and a proposal that `plan` refuses.
- `3`: `paginate` stopped a fetch that does not end. See its table above.

### Known limits

- The review reads descriptions, so a label that is not on its own line can hide a section, as in
  `jw-align.sh`.
- `updated` on a container changes only when someone edits the container. The `stale` rule therefore
  counts the updates of its children too.
- `check` cannot tell a container with no child from one whose children the probe did not fetch. Give
  `--expect probe=N`, so that `meta.expected` shows the probe was counted.
- The server count and the pages come from separate calls. An issue created or closed between them
  makes a count differ, and `check` exits 2. A count that is higher than the records held means the
  project changed during the fetch. Run the review again. A count that is lower means a page is missing.
- The mod writes an inline page to a file directly. It never fetches a page twice to get a file.

## `jw-sections.sh` — the sections of a description

```bash
printf '%s' "$description" | bash "${JW_ROOT}/scripts/jw-sections.sh"
```

The script reads a plain description on stdin and prints one compact JSON object with sorted keys. Each key is a section that the description holds: `purpose`, `kpis`, `in_scope`, `out_of_scope`, `decisions`, `ends_when`, or `admission_test`. The value is the text of that section. The parser is `sections` in `jw-sections.jq`, the one that `jw-align.sh` and `jw-review.sh` share, so the accepted headings are the ones in `references/hierarchy.md`. Empty input, or text with no label, prints `{}`. An argument exits 2. The script makes no Jira call and reads no settings.

The `chain_context` tool of the mod runs it on the description of each ancestor. The mod turns an ADF description into plain text first, because the parser reads lines.

## `jw-chain.sh` — resume a merge chain

```text
jw-chain.sh get <key>
jw-chain.sh set <key> <step> [--pr N] [--branch B]
jw-chain.sh clear <key>
```

`get` prints one JSON object with `key`, `step`, `pr`, `branch`, and `updated` (UTC).
The PR number and branch start as `null`. A later `set` keeps each value unless you supply it.
The steps below are in order. `set` accepts the current step or any later step.

```text
kickoff spec spec-approved build review pr watch merge-approved merged done
```

Each issue has a private `<key>.json` file in `${JW_CHAIN_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/jira-workflow/chain}`.
`set` replaces the file atomically. `clear` removes it. Both commands exit 0 on success.
Both commands lock the issue during a write. If a process dies holding the lock, first verify that no writer is active.
Then remove the empty `<key>.json.lock` directory and retry.
`get` exits 0 on a hit and 1 on a miss. Invalid input or a tool failure prints `JW-CHAIN FAILED: <reason>` on stdout and exits 2.

## `jw-gh-evidence.sh` — merged-PR DoD evidence

```bash
bash "${JW_ROOT}/scripts/jw-gh-evidence.sh" PROJ-1234
```

jira-done's DoD check needs one fact: is there a merged PR for this issue?
`jw-gh-evidence.sh` runs the two-lookup fallback and prints the found PR as
`{number,title,url}` compact JSON. The lookups run in this order: issue-key
search, then branch-head search. The issue-key search catches a PR whose source
branch is already gone under auto-delete-branch.

- **Exit 0:** found. Stdout is the PR JSON.
- **Exit 1:** `gh` ran fine, and neither lookup found a merged PR.
- **Exit 2:** `gh` is missing, unauthenticated, or the call itself failed.
  This is not the same as exit 1. An absent or broken `gh` produces the
  same empty output as a genuine no-merged-PR result, and the two mean
  opposite things. Report "could not check", never "no merged PR found".

The branch-head fallback runs only inside a git repo with a checked-out
branch. If the script runs outside a git repo, or with no checked-out branch,
the fallback does not run. That is not a `gh` failure. The script exits 1, the
same as "no merged PR found by either lookup", and not 2.

Set `JW_GH_KEY_ONLY=1` to search only by issue key. The child audit uses this setting because siblings share one checkout.

## `jw-epic-audit.sh` — closure evidence for each child

```bash
bash "${JW_ROOT}/scripts/jw-epic-audit.sh" PROJ-997 "$children_file"
```

Pass one JSON array of `{key,status,summary}` from the live child query. Use strings for all three fields.
Only the literal status `Done` triggers a lookup. The script calls `jw-gh-evidence.sh` with the child key.
Set `JW_GH_EVIDENCE` to an executable path to substitute a test helper.
The audit makes no Jira calls and writes no cache entries.

The script prints one compact JSON object with `parent`, `children`, and `counts`.
Each child keeps its input order and has a `key`, `status`, and `verdict`.
The verdict is `ok`, `no-merged-pr`, `evidence-unavailable`, or `not-done`.
Only `ok` includes a `pr` object with `number`, `title`, and `url`.
The counts use the keys `ok`, `no_merged_pr`, `evidence_unavailable`, and `not_done`.

- Exit 0 means every child is `ok`, including an empty array.
- Exit 1 means at least one child is `no-merged-pr` or `not-done` and every lookup completed.
- Exit 2 takes precedence when any child has unavailable evidence. Invalid input also returns 2 and produces no report.

## `jw-parent-walk.sh` — the bundled Step 3.5 cache walk

```bash
bash "${JW_ROOT}/scripts/jw-parent-walk.sh" PROJ-1234 Done
bash "${JW_ROOT}/scripts/jw-parent-walk.sh" PROJ-1234 Done --no-walk
```

jira-done's Step 3.5 used to run `issue set-status`, then `issue get`. When a
parent existed, it then ran `issue set-child-status` and `issue get` again.
That made four `jw-cache.sh` calls for the common case. `jw-parent-walk.sh`
runs the same four and prints one verdict:

```json
{"walked": false}
{"resolved": false, "need": "parent-lookup", "key": "PROJ-1234"}
{"resolved": true, "parent": null}
{"resolved": true, "parent": "PROJ-997", "parent_cached": true, "children": {"PROJ-1234":"Done"}, "all_known_done": true}
```

`--no-walk` records the close and stops there. Pass it when the epic
criterion is off for this issue type. A `need: "parent-lookup"` result means
the parent is unknown: resolve it live, record it with `jw-cache.sh issue
set-parent`, then call this script again. `set-status` is a patch, so
re-running it costs nothing.

`parent_cached` reports whether the parent already had a cache record
*before* this call's own write. The script must read it before
`set-child-status` runs, because that write upserts a missing record and would
otherwise mask a genuine miss. Treat `parent_cached: false` the same as an
incomplete `children` map. The cache cannot yet vouch for completeness, so the
caller still needs a bounded JQL pass, even when every entry present reads
`Done`.

Neither field says that the parent's own DoD is met. jira-done still fetches
the parent and reads its DoD in prose before it offers to close the parent. See
"Never infer a parent's DoD from its children being done" in
`skills/jira-done/SKILL.md`.
