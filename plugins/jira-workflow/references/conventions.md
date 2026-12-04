# Project Conventions

All project-specific values (project keys, branch prefix) come from
`.jira-workflow.json` at the repo root. `.jira-workflow.local.json` can
override them.

Below, `{jira_project}` stands for one of the configured `jira_projects`. If a
skill takes no explicit project, use `default_project` instead. `{user_prefix}`
stands for your configured `user_prefix`.

| File                        | Purpose                                                  | Committed?      |
| --------------------------- | -------------------------------------------------------- | --------------- |
| `.jira-workflow.json`       | Shared project settings                                  | Yes             |
| `.jira-workflow.local.json` | Per-developer overrides                                  | No (gitignored) |
| `.jira-workflow.cache.json` | Cached Jira metadata (transitions, field roles, sprints) | No (gitignored) |

Skills read transition IDs and the story-points field from this cache instead of
calling Jira's transition/field-metadata APIs repeatedly. It self-heals: when a skill
needs an uncached entry, it fetches the entry live and writes the result back.

## Jira Workflow States

**The project's own workflow is authoritative, not this table.** These are
the state names the plugin's examples use. A real project may name them
differently, omit some, or add others. Resolve the actual states from the
transition cache (`jw-cache.sh transition get`) or, on a miss, from
`listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`). Never gate behavior on a status name that
appears only here.

| State                  | Meaning                                    |
| ---------------------- | ------------------------------------------ |
| Backlog                | Accepted into backlog; not yet in a sprint |
| In Progress            | Actively being worked on                   |
| In Review *(optional)* | PR open; awaiting code review              |
| Done                   | PR merged, DoD met                         |

Many workflows have no review state and go `In Progress → Done`.
`jira-pr` skips its transition on those projects. `jira-done` accepts any
status that has a Done transition in the workflow, including `Backlog`.

For filtering rather than transitioning, prefer Jira's built-in
`statusCategory` field (`To Do` / `In Progress` / `Done`) over status names.
Every project has it. It catches terminal statuses under other names, such as
`Declined`, `Won't Do`, and `Rejected`, that a `status != Done` filter misses.

**One deliberate exception: the backlog filters in `jira-groom` and
`jira-sprint-plan` stay name-based.** Both target accepted, unscheduled
work. `statusCategory = "To Do"` is wider. A project can gate acceptance
with a status such as `Proposed`, `Triage`, `Intake`, or `Needs Triage`, and
Jira files those in the To Do category. A category filter would pull
unaccepted requests into grooming and sprint planning. A flow with such a gate
reads `Proposed → Backlog` (by automation) `→ In Progress → Done`.

If your project uses a name other than `Backlog` for its accepted backlog,
edit the JQL in those two skills. No config key controls it. A wrong default
silently corrupts a planning session instead of failing.

## Transitions That Require Fields

Some transitions open a screen and demand fields before Jira accepts them.
`listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`) reports this as `hasScreen: true` on the
transition. A bare `transitionJiraIssue` call to such a transition fails:

```
Field Resolution is required.
```

`Declined` (and similar statuses such as `Won't Do` and `Rejected`) is the
common case. It requires a `resolution`. A project can allow Cannot Reproduce,
Duplicate, Won't Do, and Working as Intended. Each value has a
project-specific id, so read the ids and never hardcode them.

**Procedure — for every skill that transitions an issue:**

1. Fetch the transition's required fields and their allowed values in one
   call: `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`) with `expand: "transitions.fields"` and
   the `transitionId`.
2. Prompt the user to pick from `allowedValues` for each required field.
3. Call `transitionJiraIssue` with `fields: {"resolution": {"id": "..."}}`
   (plus any other required field).

**The transition cache does not record `hasScreen`.** On a cache hit, a skill
skips `listJiraIssueTransitions` (V1: `getTransitionsForJiraIssue`) entirely and learns about the screen only
when the write fails. That is the expected path, not a bug. Treat
`Field ... is required` as a recoverable error, run the procedure above, and
retry the same transition id. Do not clear or distrust the cached id. The id was
correct, and only the field payload was missing.

**Reopening:** an issue that carries a `Resolution` from an earlier close can
refuse a transition back into an active state. Clear the resolution explicitly
with `fields: {"resolution": null}` in the same call. If you omit the key, the
old resolution stays.

## Fetching Custom Fields

On the V2 connector, a custom field does not appear as `fields.customfield_<id>`. It appears under
`fields.customFields`, by label, as `{id, value}`, and a field with no value is omitted. Read a
field by the `id` inside the entry. See "Custom fields" in `references/atlassian-connector.md`.

`getJiraIssue` and `searchJiraIssuesUsingJql` return a **fixed default field
set** when `fields` is absent. The set holds these fields: summary, description,
status, issuetype, priority, labels, components, assignee, reporter, created,
updated, resolution, project.

That set holds no custom field. Story points, the sprint field, and `parent`
are absent from a default response, even on an issue that has them. A live test
showed this. A default `getJiraIssue` returned none of the three. The same call
with `fields: ["parent","customfield_10020","customfield_10048"]` returned all
three.

An absent field is not an empty field. A skill that reads points or the epic
link from a default response sees `undefined` and reports a gap. That result
is a false FAIL on a complete issue. The cached field ids exist to prevent it,
and a default fetch defeats them silently. The response is well formed, and the
criterion still runs.

### Fetch twice

`points-field get <project> <issue type>` and `points-scale <issue type>` both
take the issue type. Only the issue supplies its type. One "resolve, then
fetch" pass therefore cannot work.

1. **Fetch the built-ins.** Call `getJiraIssue` with no `fields` argument.
   `issuetype`, `summary`, `description`, `status`, and `assignee` all arrive
   in the default set. The skill already makes this call.
2. **Resolve against the returned type.** Run `points-scale <type>`,
   `points-field get <project> <type>`, `field get <project> <type>
   epic_link`, and `sprint-field get <project>`.
3. **Fetch the custom fields.** Call `getJiraIssue` again. Name each resolved
   id in `fields`. Name `parent` too when the epic criterion is on and the
   `epic_link` role did not already resolve to it. `parent` is not a default
   field, and on an unresolved role nothing else names it. `fields` replaces
   the default set, so name any built-in you still need or carry it forward
   from step 1.
4. **On a cache miss, use `fields: ["*all"]`.** The fallback candidates
   (`customfield_10016`, `customfield_10028`, `customfield_10014`,
   `customfield_10008`, `epic`) appear only there. A fallback scan over a
   default response always fails.
5. **Record what the scan found, including nothing.** Write the resolved id
   back with `points-field put` or `field put`. When no candidate is present,
   write the absence: `field put <project> <type> epic_link
   '{"field_id":null}'`. `get` then returns that object and exits 0, and the
   caller skips the criterion. Without it the `*all` fetch repeats on every
   run, because a miss cannot say "already looked, found none". See "The
   field role registry" in `references/helper-scripts.md`.

Skip a resolution when its criterion is off for that type. Then leave the
field out of `fields`. Skip fetch 2 when it would request nothing.

A JQL search needs one call. Each result carries its own `issuetype`, but the
query runs before the results name any type. Build `fields` before the query.
Include the built-ins the skill displays, `parent` when the epic link is in scope, and
every id from `jw-cache.sh field ids <project>` for each project in scope. On
exit 1 the cache holds no ids, so name the fallback candidates from step 4 instead.
Resolve the scale and the field per type after the results arrive.

A skill that runs the DoR check fetches once instead. `jw-dor.sh` resolves the
type after the fetch, so the skill names every cached id up front. See
"Running the DoR Check".

### Do not reach for JQL instead

JQL carries the same default set, so it needs the same explicit `fields`. For
a read-after-write it is worse: the search index lags writes by seconds and
can return a stale value. Use `getJiraIssue` with `fields` for a known key.
Use JQL only to find keys.

## Running the DoR Check

`jira-start` and `jira-quality` run the Definition of Ready check with
`jw-dor.sh`. The rules are mechanical, so a script runs them and no agent is
needed. `references/helper-scripts.md` holds the contract.

### 1. Fetch once

Derive the project from the key prefix. Run `jw-dor.sh fields <project>`.
Pass its output as `fields` to `getJiraIssue`, with `responseContentFormat:
"markdown"`. The array names the built-ins, `parent`, and every cached field
id, so a warm cache needs no second fetch. A cold cache gets `["*all"]`. That
fetch already holds every field, so run `check --fetched all` on it at once.

### 2. Write the issue to a file and check it

Keep only what the check reads: `summary`, `description`, `assignee` (`null`
when unset, else the `accountId` alone), `status`, `issuetype` (`name` and
`hierarchyLevel`), and `parent`. Keep each custom field the array named as
well. Drop the rest, and pass the description as received. The response nests the issue under
`issues.nodes[0]`. The script accepts that shape, but its avatar URLs and
status links make it long to write out. A file lets a rerun read the issue
without writing it again.

```bash
f="${TMPDIR:-/tmp}/jira-dor-PROJ-1234.json"
cat > "$f" <<'JSON'
{"key":"PROJ-1234","fields":{ ... }}
JSON
bash "${JW_ROOT}/scripts/jw-dor.sh" check "$f"
```

On the V2 connector, add `--omitted-is-unset`: `check --omitted-is-unset "$f"`. That connector omits a
requested field that has no value, so an unset field and an unrequested field look alike, and the flag
tells the script to read a field that the cache names and the issue lacks as unset. It also files a
custom field under `customFields`, by label, as `{id, value}`. Keep `customFields` as received. The
script lifts each field to its id. See "Custom fields" in `references/atlassian-connector.md`.

### 3. Handle the exit code

- **0:** read the report.
- **3:** the report is partial, because a field the cache could not name is
  missing from the issue. Fetch again with `fields: ["*all"]`, write the file
  again, and run `check --fetched all "$f"`. Never read gaps from a partial
  report. A cold-cache fetch already used `["*all"]`, so it never gets exit 3.
- **2:** the input or the config is wrong. Show the message and fix the input.
  Stop on a config error. Never guess a verdict.

### 4. Review an acceptance-criteria gap

The label match is strict on purpose. A gap with `second_opinion: true` gets a
second reading. Read the description you already hold, and answer one
question: does it state explicit, testable conditions that define done, in a
form the match missed?

Accept it when the description holds one of these:

- a list of testable conditions under a heading the match does not know, such
  as `Done when`, `Success criteria`, `Expected behavior`, or `Requirements`;
- an inline `AC:` line that states a testable condition.

Do not accept it when:

- the summary or the title only implies the criteria;
- the criteria live in a linked document, a comment, or the parent epic;
- the text states a goal, such as "should work well", with no condition a
  reviewer can check.

When in doubt, keep the gap. When you accept, run `check --accept
acceptance_criteria "$f"`, with `--fetched all` if step 3 needed it. Show the
lines you relied on in the report, under the label "accepted on review", so
the user can overrule you. The script adds a note to the report.

### 5. Record what the scan found

Write each entry in `discovered` to the cache, so the next run hits it:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" points-field put PROJ Story '{"field_id":"customfield_10028","type":"number"}'
bash "${JW_ROOT}/scripts/jw-cache.sh" field put PROJ Story epic_link '{"field_id":"parent"}'
```

Do not write an absence after this check. A scan that finds no field on one
issue does not show that the project has none. A team-managed orphan Story
carries neither `parent` nor `customfield_10014`, and a cached
`{"field_id":null}` would switch the criterion off for the whole type.

## Commit Message Convention

All commits must include a `Jira-Issue` git trailer in the commit body:

```
Short summary line (imperative, under ~50 chars)

Optional extended description wrapping at 72 chars.

Jira-Issue: {jira_project}-1234
```

Put the trailer on its own line, with a blank line between it and the body.
The soft-warn hook fires when a `git commit` call has no trailer.
The hook exempts branches listed in `branch_excludes` in `.jira-workflow.json`.

## Branch Naming

```
{user_prefix}/{jira_project}-KEY-<short-description>
```

Set `user_prefix` in `.jira-workflow.local.json`. If you do not set it, omit it
and use `{jira_project}-KEY-<short-description>`.

Examples (with `jira_project: MYPROJ`, `user_prefix: jsmith`):
- `jsmith/PROJ-1234-fix-handler`
- `jsmith/PROJ-891-readme-fixes`

The project key in the branch name is the primary signal for issue association.

## Issue Hierarchy

**The project's own issue-type set is authoritative, not this sketch.** The
sketch names only the levels. It names no work item type, because a site
defines its own. Resolve the real set with the `mcp__jira-workflow__issue_types`
tool. `createJiraIssue` rejects a type that the project has not defined, so do
not send a name that appears only here.

```
[Strategic Initiative]     optional, where the site defines it
└── [Program]              optional
    └── [Project]          optional
        └── Epic
            └── work item  the types the site defines at this level
                └── Sub-task (use sparingly)
```

- Epics hold one capability that takes several sprints
- Work items are sprint-plannable units
- Subtasks are only for parallelizable work within a single work item
- The bracketed types above Epic are containers, not sprint-plannable units

Real projects vary. An investigation type may be `Discovery`, `Spike`, or
absent. `Incident`, `Support`, `Operations`, and `Vulnerability` are common
additions. The plugin reads levels from `hierarchyLevel` in the type metadata,
never from a type name. `references/hierarchy.md` defines the types above Epic
and says which type fits which work.

## PR ↔ Issue Linkage

When you open a PR:
- Reference the project key in the title: `fix(area): {jira_project}-1234 short description`
- Include a link to the Jira issue in the PR body
- The jira-pr skill posts a comment on the Jira issue with the PR URL
- After the PR opens, watch it and run a review round for each review event. Re-request Copilot
  after every push to a PR that Copilot has reviewed. `jira-pr` Step 4 has the commands.

## Agile Stance Configuration

`agile_stance` in `.jira-workflow.json` controls plugin behavior
(override in `.jira-workflow.local.json` for a personal setting):

| Stance       | Behavior                                                                       |
| ------------ | ------------------------------------------------------------------------------ |
| `textbook`   | Enforces DoR, DoD, INVEST; corrects deviations with warnings                   |
| `pragmatic`  | Suggests best practices as defaults; never blocks                              |
| `structural` | Enforces issue format and quality gates; relaxed about sprint/ceremony process |

Default (if not set): `pragmatic`

## Jira Comment / Description Markup

Use plain prose with markdown-style structure (`-` bullets, `**bold**`,
`[text](url)` links, fenced code blocks). The Atlassian MCP renders this
correctly in Jira. This rule is the single source of truth. Skills that
post comments or descriptions (`jira-comment`, `jira-pr`, `jira-create`)
must follow it.

## Signal Hierarchy for Issue Association

To decide which Jira issue a session belongs to, weigh signals in
this order:

1. **Branch key** — a project key in the current branch name
   (e.g. `feat/PROJ-1234-foo`). Authoritative when present.
2. **Commit trailer keys** — `Jira-Issue: PROJ-XXXX` trailers on commits
   on this branch. Authoritative when present. Counts even for direct
   commits to `main` that carry a trailer.
3. **File-path keywords + conversation summary** — when neither signal
   above resolves a key, the analyzer builds a JQL search. The search uses path
   tokens, any `free_text` the user typed, and a `conversation_summary`
   the main agent wrote. This yields candidate issues to pick from, not
   a single authoritative key.

The main agent writes the `conversation_summary` when git signals alone
cannot identify the work scope. Make it a 1–3 sentence summary: domain,
files involved, errors, and action verbs.
