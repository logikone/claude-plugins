---
name: jira-setup
description: >
  Use when the user wants to set up or update jira-workflow configuration for the current
  project. Triggers on: "set up jira-workflow", "configure jira plugin", "create jira config",
  "update jira settings", "init jira-workflow", or "make sure local config is gitignored".
version: 0.1.1
argument-hint: ""
allowed-tools: ["Bash", "Read", "Write", "Edit"]
---

# Jira Setup

Read [host instructions](../../references/hosts.md) before running this workflow.

Configure the jira-workflow plugin for the current project. This skill creates or updates
`.jira-workflow.json` (shared, committed), `.jira-workflow.local.json` (personal,
gitignored), and `.jira-workflow.cache.json` (personal, gitignored, machine-generated
Jira metadata cache). Run it at any time. It handles first-time setup and updates to
existing config.

## Step 1 — Detect Project Root and Existing Config

Run:

```bash
root=$(bash "${JW_ROOT}/scripts/jw-config.sh" root)
echo "root:$root"
[ -f "$root/.jira-workflow.json" ]       && echo "shared:exists"  || echo "shared:missing"
[ -f "$root/.jira-workflow.local.json" ] && echo "local:exists"   || echo "local:missing"
```

`jw-config.sh root` owns this rule. Never run `git rev-parse --show-toplevel` here.
A linked worktree has its own toplevel, so the bare git command writes a second
`.jira-workflow.json` into the worktree and shadows the real one.

In a worktree of a project that has no config yet, `root` is the worktree. This is
intended: the shared file lands on the worktree branch and merges. Removing the
worktree deletes the local file and the cache, so rerun this skill in the main
checkout to keep them.

Report findings to the user:
- "Found existing `.jira-workflow.json`. No `.jira-workflow.local.json`."
- "No config files found — starting fresh."
- "Found both config files."

If a file exists, read its current values with the Read tool. Use those values as
pre-selected defaults in all pickers.

### Legacy Config Migration

If the shared config has `jira_project` (a single string) and no `jira_projects` (the
new list field), it predates multi-project support. Offer to migrate:

```
Found a single-project config (jira_project: "[value]").
Multi-project support needs jira_projects (a list) and default_project.

[1] Migrate now — jira_projects: ["[value]"], default_project: "[value]"
[2] Migrate and add more projects now
[3] Skip (keep using the legacy field for now)
```

- **[1]:** set `jira_projects` to a single-entry list containing the old value, and
  `default_project` to that same value. Drop `jira_project` when you write the file.
- **[2]:** do the same as [1]. Then run the `jira_projects` picker from Step 3 below,
  so the user can add more projects before moving on.
- **[3]:** skip migration. Do not write `jira_projects` or `default_project`. Leave
  `jira_project` as the only project field. Every later step in this skill must work
  with a `jira_project`-only file. Treat that file as an implicit single-entry
  `jira_projects` list wherever this skill reads project config for its own logic.
  The cache seed pass in Step 5 is one example.

## Step 2 — Choose Configuration Mode

Present this picker:

```
How would you like to configure your jira-workflow settings?

[1] Interactive — I'll walk through each setting one at a time with explanations
[2] Table — I'll show all current/default values at once; you tell me what to change
```

Remember the chosen mode. Apply it to both shared and local config. Do not ask again.

## Step 3 — Configure Shared Config (`.jira-workflow.json`)

### Interactive Mode

Walk through each field in order. Show a short explanation, then the current value
(from the file, or the default), then the picker.

---

**`jira_projects`** (required, unless the user chose [3] Skip in Legacy Config
Migration above. In that case, skip this field and the `default_project` field
below. The file keeps its existing `jira_project` value untouched, and the
write step later writes `jira_project` as before, not `jira_projects`/`default_project`)

> The Jira project keys this repo tracks — the uppercase prefix on each project's issues
> (e.g. `WEB`, `API`, `MOBILE`). Most repos need one. List more if this repo tracks
> work across several Jira projects.
>
> Current value: `[comma-separated list, or none if new]`

Accept free-text input, comma-separated (e.g. `WEB, API`). Re-prompt if the user leaves
this required field empty. Normalize to uppercase and strip whitespace around each entry.

---

**`default_project`** (required)

> The configured project that a skill uses when it needs one and the user names none
> (creating an issue, searching, grooming the backlog, sprint planning). It must be one
> of the `jira_projects` you set above.
>
> Current value: `[value, or the first entry in jira_projects if new]`
>
> `[1] [project 1]  [2] [project 2]  ...` (one option per entry in `jira_projects`)

If the user configured only one project, skip this picker and set `default_project` to
that project automatically. Report this in the confirmation summary.

---

**`agile_stance`**

> Controls how strictly jira-workflow enforces Jira hygiene when you start or complete
> issues:
> - **pragmatic** — warns on gaps (missing description, no story points, etc.). It never
>   blocks you. Default for most teams.
> - **textbook** — enforces Definition of Ready and Definition of Done. Blocks workflows
>   until you fix the gaps. For teams that want a strict process.
> - **structural** — enforces issue formatting only (title, description structure).
>   Relaxed on sprint and process gaps. For teams with a lightweight process.
>
> Current value: `[value, or pragmatic]`
>
> `[1] pragmatic  [2] textbook  [3] structural`

---

**`points_scale`**

> Sets the story point scale used to estimate issues:
> - **tshirt** — XS / S / M / L / XL. Relative sizing without numeric pressure.
> - **fibonacci** — 1 / 2 / 3 / 5 / 8 / 13 / 21. Classic agile scale for uncertainty.
> - **linear** — 1 through 10. Simple numeric scale.
> - **none** — no story point tracking.
>
> Current value: `[value, or tshirt]`
>
> `[1] tshirt  [2] fibonacci  [3] linear  [4] none`

---

**`sprint_auto_add`**

> Controls what happens when you run `jira-start` on an issue not yet in the active
> sprint.
> - **false** — ask before adding the issue to the sprint (safe default).
> - **true** — add the issue to the active sprint without asking.
>
> Current value: `[value, or false]`
>
> `[1] false  [2] true`

---

**`branch_excludes`**

Show the current list (or the defaults `["main", "master"]` if no file exists):

> Branch names and glob patterns that the commit validation and branch detection
> hooks ignore. A branch that matches any pattern skips those two checks. The session
> start hook and the context monitor run on every branch. Glob syntax is standard
> (`*` matches anything, `?` matches one character).
>
> Current list:
> ```
> [one entry per line]
> ```
>
> `[1] Keep as-is  [2] Reset to defaults (main, master)  [3] Edit manually`

If [3]: ask the user to describe the changes in free text (e.g. "add develop, remove
master"). Apply the changes and show the result:

> Updated list:
> ```
> [new list, one entry per line]
> ```
>
> `[1] Confirm  [2] Edit again`

---

**`github_repo`** (optional)

> The URL of this project's GitHub repository. `jira-routine` uses it for remote agent
> git context. Leave blank to skip.
>
> Current value: `[value, or none]`

Accept free-text input (URL) or empty to skip.

---

After you collect all fields, show a confirmation before writing. If the user chose
[3] Skip in Legacy Config Migration, show `jira_project` (its existing value, unchanged)
instead of the `jira_projects`/`default_project` rows below. The project field does
not change for that user:

```
Ready to write .jira-workflow.json:

  jira_projects:   [comma-separated list]
  default_project: [value]
  agile_stance:    [value]
  points_scale:    [value]
  sprint_auto_add: [value]
  branch_excludes: [comma-separated list]
  github_repo:     [value or (none)]

[1] Save  [2] Go back and edit
```

### Table Mode

Read the current file values (or use defaults). Show a table. If the user chose [3]
Skip in Legacy Config Migration, show a single `jira_project` row (its existing value,
unchanged) instead of the `jira_projects`/`default_project` rows below. The project
field does not change for that user:

```
Field            Current/Default    Description
──────────────────────────────────────────────────────────────────────
jira_projects    [value]            Jira project keys this repo tracks (required)
default_project  [value]            Default project when none is given (required)
agile_stance     pragmatic          Quality gate behavior
points_scale     tshirt             Story point scale
sprint_auto_add  false              Auto-add to sprint on jira-start
branch_excludes  main, master       Branches that skip commit and branch checks
github_repo      (none)             GitHub repo URL for PR linking
```

Then:

```
[1] Make changes   [2] Looks good, save it
```

If [1]: accept free-text changes ("set agile_stance to textbook, add develop to
branch_excludes"). Apply them, show the updated table, and present the picker again.
Repeat until [2].

### Write

Read the existing `.jira-workflow.json` first. Change only the keys this step
collected. Keep every other key exactly as it is: `projects`, `issue_types`,
`require_epic_link`, and any key this skill does not list. The Write tool replaces
the whole file, so write the complete merged object. A re-run must never drop a
per-project or per-type override that someone set by hand.

Write `.jira-workflow.json` with the Write tool. Report which fields changed and which
stayed the same. On first run, report all fields as newly set.

## Step 4 — Configure Local Config (`.jira-workflow.local.json`)

Use the mode chosen in Step 2. Do not ask again.

### If `.jira-workflow.local.json` does not exist

Go straight into the config flow below. Do not ask whether to create the file.

### If `.jira-workflow.local.json` exists

Present:

```
Found existing .jira-workflow.local.json.

[1] Update local config   [2] Skip
```

If [2]: skip to Step 5.

### Interactive Mode

---

**`user_prefix`**

> Your personal prefix for branch names. `jira-start` names each branch
> `<user_prefix>/PROJ-123-short-desc`. Leave blank for no prefix.
>
> Current value: `[value, or none]`

Accept free-text input or empty to skip.

---

**Optional scripts for `jira-start --through merge`**

Ask for the executable paths for `watch_script` and `merge_script` if the user wants the merge chain.
Each script takes the PR number. Both settings have no default.
Include each selected path in the confirmation summary.

---

**Override a shared setting?**

> You can override any shared `.jira-workflow.json` value here. Local values always win.
> Use this to set a stricter or looser `agile_stance` than your team default.
>
> `[1] No overrides  [2] Override agile_stance  [3] Override points_scale  [4] Override sprint_auto_add`

If the user picks an override, show the same picker and explanation used in Step 3 for
that field.

---

Show a confirmation summary before writing:

```
Ready to write .jira-workflow.local.json:

  user_prefix:  [value or (none)]
  [any overrides listed here]

[1] Save  [2] Go back and edit
```

### Table Mode

Show the current local file values (or empty defaults) with one-line descriptions:

```
Field            Current/Default    Description
────────────────────────────────────────────────────────────────────
user_prefix      (none)             Your branch name prefix
watch_script     (none)             Arm the PR watcher
merge_script     (none)             Merge the approved PR
agile_stance     (inherited)        Override team agile_stance
points_scale     (inherited)        Override team points_scale
sprint_auto_add  (inherited)        Override team sprint_auto_add
```

Then:

```
[1] Make changes   [2] Looks good, save it
```

Accept free-text changes, apply them, show the updated table, and confirm before
writing.

### Write

Read the existing `.jira-workflow.local.json` first, and keep every key this step did
not collect. The Write tool replaces the whole file, so write the complete merged
object. Then write `.jira-workflow.local.json` with the Write tool. Report what you set.

## Step 5 — Transition & Field Cache

Populate `.jira-workflow.cache.json` (local, gitignored) so other skills can look up
transition IDs, custom field ids, and the project's sprints without repeated live Jira
calls. Every skill that reads this cache self-heals a cache miss on its own. This step
seeds only what it can find up front.

### Ensure the file exists

Run:

```bash
root=$(bash "${JW_ROOT}/scripts/jw-config.sh" root)
[ -f "$root/.jira-workflow.cache.json" ] && echo "cache:exists" || echo "cache:missing"
```

If the file is missing, create it with the Write tool and the `{}` scaffold before you
continue.

### If the cache already has content

Read the file. If `transitions`, `fields`, or `story_points_field` already
holds entries, ask:

```
Found an existing .jira-workflow.cache.json with cached data.

[1] Keep existing cache   [2] Clear and reseed
```

If [1]: skip the transitions/story-points seed pass below. Still run cloud ID
discovery next, if `cloud_id` is not cached.

If [2]: overwrite the file with the `{}` scaffold, then continue below. This also
clears `cloud_id`, so cloud ID discovery below re-fetches it.

### Discover the Atlassian cloud ID (once)

Check the cache first:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" cloud-id get
```

On exit 1, call `getAccessibleAtlassianResources` and
cache the returned site's `id`:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" cloud-id put <id>
```

If the call returns more than one site, ask the user which one this repo's Jira
projects live on before caching. This plugin assumes one Atlassian cloud
instance per repo config.

### Seed transitions and fields, per configured project (best-effort)

This subsection seeds only statuses that already have at least one issue. A skill fills
in the rest the first time it hits a cache miss. That self-heal logic lives in the
other skills, not here. Repeat this whole subsection for every project in
`jira_projects` (or the single implicit project, if the config was not migrated).

For each `{project}` in `jira_projects`:

1. Find the distinct issue types in `{project}`. Call
   `searchJiraIssuesUsingJql` with
   `project = {project} ORDER BY issuetype` and read the `issuetype` field of each
   returned issue.
2. For each issue type, sample issues across distinct statuses. Call
   `searchJiraIssuesUsingJql` with
   `project = {project} AND issuetype = "{type}" ORDER BY status`. One issue per
   distinct status is enough. Skip statuses that already have a sample.
3. For each sampled issue, call `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`; V2 detail in `$JW_ROOT/references/atlassian-connector.md`)
   and record every transition that it returns, one `put` per target status:

   ```bash
   bash "${JW_ROOT}/scripts/jw-cache.sh" transition put {project} {issueType} {fromStatus} {toStatus} <id>
   ```
4. For each issue type found in step 1, discover the story-points field:
   1. Call `getJiraIssueTypeMetaWithFields`.
   2. Scan the field list for name matches (case-insensitive): "Story Points", "Story
      point estimate", "T-Shirt Size", "Size", "Estimate".
   3. If exactly one field matches, cache it:

      ```bash
      bash "${JW_ROOT}/scripts/jw-cache.sh" points-field put {project} {issueType} '<json>'
      ```

      - Numeric schema field → `{ "field_id": ..., "field_name": ..., "type": "number" }`.
      - Select-list schema field → `{ "field_id": ..., "field_name": ..., "type":
        "option", "values": [...] }`. Build `values` from the field's `allowedValues`,
        one entry per option: `{ "id": "<option id>", "value": "<option label>" }`.
        Cache the option IDs, not only the labels. A later write to the field
        requires the ID.
   4. Compare the type of the resolved field with the configured `points_scale`.
      Report a mismatch before you move on. `tshirt` needs a field of type
      `option`. A numeric scale (`fibonacci`, `linear`) needs `number`. When
      they disagree, say so plainly and name both sides:

      ```
      points_scale for PROJ/Story resolves to "tshirt", but that project and
      type cache "Story point estimate" (customfield_10048, numeric). Writing
      a T-shirt size to a numeric field fails.

      Fix it for this type alone, in .jira-workflow.json:

        "issue_types": { "Story": { "points_scale": "fibonacci" } }

      That leaves points_scale as the default for every other type.
      ```

      Offer to write that key. In a repo that tracks more than one project,
      scope it to the project instead, or the next project's `Story` collides
      with it:

        "projects": {
          "PROJ": { "issue_types": { "Story": { "points_scale": "fibonacci" } } }
        }

      Choose the form from `jira_projects | length`: the flat key for one
      project, the scoped key for more.

      Compare against the **resolved** scale for the project and type:
      `jw-config.sh points-scale <issue type> <project>`, not the flat value.
      A type that already overrides the default would otherwise report a
      mismatch it does not have.

      Do not resolve the mismatch by converting sizes to numbers. The
      Fibonacci column in `references/point-scale.md` is a reading aid, not a
      conversion table. Applying it would silently redefine what the team's
      existing estimates mean. Record the field as discovered, and leave the
      choice to the user.

   5. If more than one field matches, or none do, do not guess. Show the candidates as
      a picker:

      ```
      Multiple possible story-points fields found for {project}/{issueType}:

      [1] Story Points (customfield_10016)
      [2] Story point estimate (customfield_10024)
      [3] Enter a field ID manually
      [4] Skip this issue type
      ```

      Cache the field that the user picks. If the user types a field ID manually, ask
      whether it is numeric or a select list, and cache it accordingly. Run the
      same `points_scale` comparison from step 4 against the cached field.
      A picked field can contradict the scale, just as an auto-matched field can.
5. Discover the epic-link field from the **same** metadata response as step 4.
   It costs no extra call. Scan in this order and take the first hit:
   `customfield_10014`, `customfield_10008`, a field named "Epic Link", then
   the built-in `parent`.

   ```bash
   bash "${JW_ROOT}/scripts/jw-cache.sh" field put {project} {issueType} epic_link '{"field_id":"customfield_10014","field_name":"Epic Link"}'
   bash "${JW_ROOT}/scripts/jw-cache.sh" field put {project} {issueType} epic_link '{"field_id":"parent","field_name":"Parent"}'
   ```

   `parent` is a normal outcome, not a fallback. A modern Jira carries the
   epic link on `parent` and has no epic-link custom field at all. Record
   `parent` as the resolved id. It is a valid entry in a `fields` argument.

   Do not match on "Parent Link". That is the Advanced Roadmaps initiative
   field, which links above the epic tier.

   Record `'{"field_id":null}'` only when neither a custom field nor `parent`
   is available for this type. That means the skill cannot evaluate the
   criterion here at all. It is rare, and recording it stops every later run from
   repeating a `fields: ["*all"]` fetch to reach the same answer.
6. Seed the sprints. First resolve the sprint field. Nothing above discovered
   it:

   ```bash
   bash "${JW_ROOT}/scripts/jw-cache.sh" sprint-field get {project}
   ```

   On exit 1, discover and record it. See "Discovering the sprint field" in
   `$JW_ROOT/references/helper-scripts.md`. A project that has never
   had a sprint has no field to find. Skip the seed and say so.

   Then query
   `project = {project} AND sprint in openSprints() ORDER BY created DESC`
   with `maxResults: 1` and the resolved sprint field id in `fields`. Bound it:
   the sprint field carries an issue's whole sprint history, so an unbounded
   query reads thousands of tokens for one id. Record the array as returned:

   ```bash
   bash "${JW_ROOT}/scripts/jw-cache.sh" sprints put {project} '<the sprint array>'
   ```

   A project with no open sprint is a valid setup. Say so and move on.

### Write and report

Each `put` above already merged into `.jira-workflow.cache.json` and refreshed
`cached_at`, so no write remains. Report per project:

```
Cloud ID cached: {cloud_id}

WEB: seeded transitions for N status(es) across M issue type(s). Story-points field
  cached for M issue type(s):
    {issueType}: {field_name} ({field_id})
API: seeded transitions for N status(es) across M issue type(s). Story-points field
  cached for M issue type(s):
    {issueType}: {field_name} ({field_id})
```

## Step 6 — Gitignore Check

Run:

```bash
root=$(bash "${JW_ROOT}/scripts/jw-config.sh" root)
[ -f "$root/.gitignore" ] && echo "gitignore:exists" || echo "gitignore:missing"
grep -q "\.jira-workflow\.local\.json" "$root/.gitignore" 2>/dev/null \
  && echo "local:covered" || echo "local:missing"
grep -q "\.jira-workflow\.cache\.json" "$root/.gitignore" 2>/dev/null \
  && echo "cache:covered" || echo "cache:missing"
```

**Case 1 — Both entries present:** Report "`.jira-workflow.local.json` and
`.jira-workflow.cache.json` are already in your `.gitignore`." Take no further action.

**Case 2 — `.gitignore` exists, but one or both entries are missing:** Name each
missing file in the report. For example, if only the cache entry is missing:

```
.jira-workflow.cache.json is not in your .gitignore.
This file holds machine-generated cache data and should not be committed.

[1] Add it to .gitignore   [2] Skip
```

If [1]: use the Edit tool to append to `.gitignore`. Add only the missing entries, after
the last line:

```

# jira-workflow personal config
.jira-workflow.local.json

# jira-workflow cache (transitions, custom fields)
.jira-workflow.cache.json
```

**Case 3 — No `.gitignore` at project root:**

```
No .gitignore found at your project root.
.jira-workflow.local.json and .jira-workflow.cache.json should not be committed.

[1] Create .gitignore with these entries   [2] Skip
```

If [1]: create `.gitignore` with the Write tool:

```
# jira-workflow personal config
.jira-workflow.local.json

# jira-workflow cache (transitions, custom fields)
.jira-workflow.cache.json
```

## Step 7 — Final Summary

Print a concise summary of everything that happened:

```
jira-workflow setup complete

Files:
  .jira-workflow.json       [created | updated — N field(s) changed | unchanged]
  .jira-workflow.local.json [created | updated | skipped]
  .jira-workflow.cache.json [created | reseeded | unchanged | skipped]
  .gitignore                [updated | created | already covered | skipped]

Changed settings:
  [field]: [old] → [new]
  (omit this section if nothing changed)
```
