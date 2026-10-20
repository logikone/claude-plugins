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
needs an entry that isn't cached yet, it looks it up live and writes the result back.

## Jira Workflow States

**The project's own workflow is authoritative, not this table.** These are
the state names the plugin's examples use; a real project may name them
differently, omit some, or add others. Resolve the actual states from the
transition cache (`jw-cache.sh transition get`) or, on a miss, from
`getTransitionsForJiraIssue`. Never gate behavior on a status name that
appears only here.

| State                  | Meaning                                    |
| ---------------------- | ------------------------------------------ |
| Backlog                | Accepted into backlog; not yet in a sprint |
| In Progress            | Actively being worked on                   |
| In Review *(optional)* | PR open; awaiting code review              |
| Done                   | PR merged, DoD met                         |

Many workflows have no review state at all and go `In Progress → Done`.
`jira-pr` skips its transition on those projects; `jira-done` accepts any
status the workflow gives a Done transition from, including `Backlog`.

For filtering rather than transitioning, prefer Jira's built-in
`statusCategory` field (`To Do` / `In Progress` / `Done`) over status names.
Every project has it, and it catches terminal statuses under other names —
`Declined`, `Won't Do`, `Rejected` — that a `status != Done` filter misses.

**One deliberate exception: the backlog filters in `jira-groom` and
`jira-sprint-plan` stay name-based.** Both target accepted, unscheduled
work. `statusCategory = "To Do"` is wider. A project can gate acceptance
with a status such as `Proposed`, `Triage`, `Intake`, or `Needs Triage`, and
Jira files those in the To Do category. A category filter would pull
unaccepted requests into grooming and sprint planning. DEMO has such a gate:
its flow is `Proposed → Backlog` (by automation) `→ In Progress → Done`.

If your project names its accepted backlog something other than `Backlog`,
edit the JQL in those two skills. There is no config key for it. A wrong
default here corrupts a planning session silently instead of failing.

## Transitions That Require Fields

Some transitions open a screen and demand fields before Jira accepts them.
`getTransitionsForJiraIssue` reports this as `hasScreen: true` on the
transition. A bare `transitionJiraIssue` call to such a transition fails:

```
Field Resolution is required.
```

`Declined` (and its cousins `Won't Do`, `Rejected`) is the common case: it
requires a `resolution`. In DEMO the allowed values are Cannot Reproduce
`10005`, Duplicate `10002`, Won't Do `10001`, Working as Intended `10006` —
project-specific ids, so read them, never hardcode them.

**Procedure — for every skill that transitions an issue:**

1. Fetch the transition's required fields and their allowed values in one
   call: `getTransitionsForJiraIssue` with `expand: "transitions.fields"` and
   the `transitionId`.
2. Prompt the user to pick from `allowedValues` for each required field.
3. Call `transitionJiraIssue` with `fields: {"resolution": {"id": "..."}}`
   (plus any other required field).

**The transition cache does not record `hasScreen`.** On a cache hit, a skill
skips `getTransitionsForJiraIssue` entirely and learns about the screen only
when the write fails. That is the expected path, not a bug: treat
`Field ... is required` as a recoverable error, run the procedure above, and
retry the same transition id. Do not clear or distrust the cached id — it was
correct; only the field payload was missing.

**Reopening:** an issue that carries a `Resolution` from an earlier close can
refuse a transition back into an active state. Clear it explicitly with
`fields: {"resolution": null}` in the same call. Omitting the key leaves the
old resolution in place.

## Fetching Custom Fields

`getJiraIssue` and `searchJiraIssuesUsingJql` return a **fixed default field
set** when `fields` is absent: summary, description, status, issuetype,
priority, labels, components, assignee, reporter, created, updated,
resolution, project.

That set holds no custom field. Story points, the sprint field, and `parent`
are absent from a default response, even on an issue that has them. Verified
live: a default `getJiraIssue` returned none of the three; the same call with
`fields: ["parent","customfield_10020","customfield_10048"]` returned all
three.

An absent field is not an empty field. A skill that reads points or the epic
link from a default response sees `undefined` and reports a gap. That is a
false FAIL on a complete issue. The cached field ids exist to prevent it, and
a default fetch defeats them silently: the response is well formed and the
criterion is checked.

### Fetch twice

`points-field get <project> <issue type>` and `points-scale <issue type>` both
take the issue type. Only the issue supplies its type. One "resolve, then
fetch" pass therefore cannot work.

1. **Fetch the built-ins.** Call `getJiraIssue` with no `fields` argument.
   `issuetype`, `summary`, `description`, `status`, and `assignee` all arrive
   in the default set. This is the call the skill already makes.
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
   run, because a miss cannot say "already looked, there is none". See "The
   field role registry" in `references/helper-scripts.md`.

Skip a resolution when its criterion is off for that type. Then leave the
field out of `fields`. Skip fetch 2 when it would request nothing.

A JQL search needs one call. Each result carries its own `issuetype`, but the
query runs before the results name any type. Build `fields` before the query:
the built-ins the skill displays, `parent` when the epic link is in scope, and
every id from `jw-cache.sh field ids <project>` for each project in scope. On
exit 1 nothing is cached, so name the fallback candidates from step 4 instead.
Resolve the scale and the field per type after the results arrive.

### Do not reach for JQL instead

JQL carries the same default set, so it needs the same explicit `fields`. For
a read-after-write it is worse: the search index lags writes by seconds and
can return a stale value. Use `getJiraIssue` with `fields` for a known key.
Use JQL only to find keys.

## Commit Message Convention

All commits must include a `Jira-Issue` git trailer in the commit body:

```
Short summary line (imperative, under ~50 chars)

Optional extended description wrapping at 72 chars.

Jira-Issue: {jira_project}-1234
```

Put the trailer on its own line, separated from the body by a blank line.
The soft-warn hook fires when a `git commit` call has no trailer.
Branches listed in `branch_excludes` in `.jira-workflow.json` are exempt.

## Branch Naming

```
{user_prefix}/{jira_project}-KEY-<short-description>
```

Set `user_prefix` in `.jira-workflow.local.json`. If it is not set, omit it:
use `{jira_project}-KEY-<short-description>`.

Examples (with `jira_project: MYPROJ`, `user_prefix: jsmith`):
- `jsmith/PROJ-1234-fix-handler`
- `jsmith/PROJ-891-readme-fixes`

The project key in the branch name is the primary signal for issue association.

## Issue Hierarchy

**The project's own issue-type set is authoritative, not this sketch.** These
are the type names the plugin's examples use. Resolve the real set with
`getJiraProjectIssueTypesMetadata`; `createJiraIssue` rejects a type the
project has not defined, so a name that appears only here is not safe to send.

```
Epic
└── Story / Bug / Task
    └── Subtask (use sparingly)
```

- Epics track feature-level initiatives
- Stories/Bugs/Tasks are sprint-plannable units
- Subtasks are only for parallelizable work within a single story

Real projects vary: an investigation type may be `Task`, `Discovery`, `Spike`,
or absent; `Incident`, `Support`, `Operations`, and `Vulnerability` are common
additions. Portfolio levels above Epic (`Program`, `Project`, `Strategic
Initiative`) exist in some sites and are not sprint-plannable units.

## PR ↔ Issue Linkage

When you open a PR:
- Reference the project key in the title: `fix(area): {jira_project}-1234 short description`
- Include a link to the Jira issue in the PR body
- The jira-pr skill posts a comment on the Jira issue with the PR URL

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

To decide which Jira issue a session is associated with, weigh signals in
this order:

1. **Branch key** — a project key in the current branch name
   (e.g. `feat/PROJ-1234-foo`). Authoritative when present.
2. **Commit trailer keys** — `Jira-Issue: PROJ-XXXX` trailers on commits
   on this branch. Authoritative when present. Counts even for direct
   commits to `main` that carry a trailer.
3. **File-path keywords + conversation summary** — when neither signal
   above resolves a key, the analyzer builds a JQL search from path
   tokens, any `free_text` the user typed, and a `conversation_summary`
   the main agent wrote. This yields candidate issues to pick from, not
   a single authoritative key.

The main model writes the `conversation_summary` when git signals alone
cannot identify the work scope. Make it a 1–3 sentence summary: domain,
files involved, errors, and action verbs.
