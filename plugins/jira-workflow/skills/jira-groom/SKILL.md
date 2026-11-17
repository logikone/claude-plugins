---
name: jira-groom
description: >
  This skill should be used when the user asks to "groom the backlog",
  "clean up the backlog", "fix issues missing descriptions", "which
  tickets need AC", "backlog health check", "find issues without story
  points", "prepare the backlog for sprint planning", or "audit issues".
version: 0.1.0
argument-hint: "[project-key] [--epic PROJ-KEY] [--missing points|description|ac|assignee|epic|parent] [--all]"
allowed-tools: ["Bash", "Read", "Write", "Edit", "mcp__jira-workflow__issue_types", "mcp__jira-workflow__parent_candidates"]
---

# Jira Backlog Grooming

Read [host instructions](../../references/hosts.md) before running this workflow.

Audit the backlog for quality gaps. Surface issues that fail DoR or INVEST
criteria. Offer bulk fixes. Draft all edits and confirm before writing.

## Invocation

```
/jira-workflow:jira-groom
/jira-workflow:jira-groom --epic PROJ-800
/jira-workflow:jira-groom --missing points
/jira-workflow:jira-groom --missing parent
/jira-workflow:jira-groom --all
```

Arguments:
- `--epic PROJ-XXXX`: scope to a specific epic
- `--missing points|description|ac|assignee|epic|parent`: filter by gap type.
  `points` covers only the issue types whose scale is not `none`. Name the
  types it covers, so a partial report does not read as a whole one. When
  every scanned type is `none`, and for `epic` under
  `require_epic_link: false`, the filter has no rows to return. Say the project
  does not track that criterion, because an empty report reads as "no gaps found".
  `epic` stays the DoR epic-link criterion.
  `parent` returns the issues whose alignment verdict is `orphan`, and
  no other verdict. It returns no rows, with the same message, when
  the project defines no issue type above Epic or `require_epic_link` is `false`.
  When the run skips the alignment check, say so and do not print an empty report.
- `--all`: include In Progress issues, not only Backlog issues

## Workflow

### Step 1 — Fetch Issues

Resolve the target project. `resolve-project` returns the argument if one was
given, otherwise `default_project`. It exits 2 if the project is not in
`jira_projects`:

```bash
bash "${JW_ROOT}/scripts/jw-config.sh" resolve-project [PROJ-KEY]
```
Default query:
```jql
project = {project}
AND status = Backlog
AND sprint is EMPTY
ORDER BY priority DESC, created DESC
```

With `--all`, use `status in (Backlog, "In Progress")` in place of
`status = Backlog`.

This filter is name-based on purpose. Do not "fix" it to
`statusCategory = "To Do"`. Grooming targets accepted, unscheduled work. A
project with a pre-acceptance gate (`Proposed`, `Triage`, `Intake`) files
those statuses under the To Do category too. A category filter would
therefore drag unaccepted requests into the report. If the project's accepted-backlog
status is not named `Backlog`, change the name here. See
`references/conventions.md`.

Fetch up to 100 issues. When the user passes `--epic`, apply the epic filter.

Name the custom fields in the call's `fields` argument.
`searchJiraIssuesUsingJql` returns a fixed default field set that holds no
custom field, so a value would read as missing on every issue that has one.
The call runs before any result names an issue type, so build `fields` first:

- the built-ins the report displays;
- `parent`, when the report covers the epic link, because `parent` is neither
  cached nor a default field;
- every id from `jw-cache.sh field ids`. On exit 1 nothing is cached, so name
  the fallback candidates instead: `customfield_10016`, `customfield_10028`,
  and `story_points`.

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" field ids <project>
```

Each result carries its own `issuetype`. Resolve the scale and the field per
type with the commands below. Read the value at the resolved `field_id`. See
"Fetching Custom Fields" in
`$JW_ROOT/references/conventions.md`.

**Alignment.** Follow `$JW_ROOT/references/alignment-fetch.md` when the
run shows the summary or the user passes `--missing parent`. A `--missing` filter for
another gap needs no alignment. The project is the target project.
The pile condition is `status = Backlog AND sprint is EMPTY`. With `--all`, it is
`status in (Backlog, "In Progress") AND sprint is EMPTY`. With `--epic PROJ-KEY`,
add `AND parent = PROJ-KEY`. The pile condition never holds an `ORDER BY`,
because the recipe adds its own. The recipe fetches the pile again, with the
fields that the script needs. Keep the verdicts of the issues that this step
fetched, and ignore the others.

Alignment is advice. It never changes the DoR check in Step 2. When it cannot
finish, skip it and carry on. Print "Alignment check skipped: <reason>". The reasons
are a backlog of more than 300 issues, a Jira error, a missing connection, and a
script failure. Never stop the groom for an alignment failure.

**Hierarchy review.** When the alignment step finds orphans, end the summary with one line that
offers `/jira-workflow:jira-hierarchy-review`. The review reads the containers, which this pass
does not fetch. Offer it, and say what it does in one phrase. Never run it unasked.

### Step 2 — Evaluate Each Issue

Follow `$CLAUDE_PLUGIN_ROOT/references/analysis-routing.md` inline for `groom-backlog`.
Use the scoped issues and the rules below. On fallback, evaluate this step locally once.

For each issue, check all DoR criteria and INVEST flags. The `jw-dor.sh` entry of
`$JW_ROOT/references/helper-scripts.md` defines the DoR rubric once:
what counts as an acceptance-criteria label, the 50-character description floor,
and which criteria skip. Apply the rubric here in context. Do not pass the issues
to the script: writing out up to 100 issues costs more than reading them.

**DoR checks:**
- Description is not empty
- Acceptance criteria section present
- Story points set — the scale is per issue type, so read it per issue, not
  once for the run. A backlog can mix a type that estimates with one that
  does not:
  ```bash
  bash "${JW_ROOT}/scripts/jw-config.sh" points-scale <issue type> <project>
  ```
  On `none`, omit that issue from the `Missing points` line rather than
  counting it as a gap, the same way `require_epic_link: false` drops the
  `Missing epic` line. Do not resolve the points field for that type.
  Otherwise resolve it from the cache:
  ```bash
  bash "${JW_ROOT}/scripts/jw-cache.sh" points-field get <project> <issue type>
  ```
  - Exit 0: check the issue's value at the returned `field_id`.
  - Exit 1: fall back to `customfield_10016`, `customfield_10028`, or
    `story_points`. Once one succeeds, record it:
    ```bash
    bash "${JW_ROOT}/scripts/jw-cache.sh" points-field put <project> <issue type> '{"field_id":"...","field_name":"...","type":"number"}'
    ```

- Epic linked — skip this check when the epic criterion is off:
  ```bash
  bash "${JW_ROOT}/scripts/jw-config.sh" get require_epic_link <project>
  ```
  On `false`, omit the `Missing epic` line from the report rather than
  printing it as zero. A criterion nobody asked for should not occupy a row.
- Assignee set

Check dependencies (the 6th DoR item) manually — see jira-quality.

Read the stance. The INVEST checks below run only under `textbook`:

```bash
bash "${JW_ROOT}/scripts/jw-config.sh" get agile_stance <project>
```

**INVEST checks (textbook stance only):**
- Too large: XL with no subtasks. Suggest splitting.
- Not testable: no AC. Flag it.
- Not estimable: no points and a vague description. Flag it.

Both point-derived checks — "Too large" and "Not estimable" — are off for an
issue whose type resolved to `none`. Such an issue has no size to read. Drop those
issues from the `Too large (XL)` row as well. "Not testable" still applies to
them: it reads AC, not points.

### Step 3 — Generate Gap Report

Group issues by gap type. Show this summary:

```
Backlog Grooming Report — 47 issues scanned

Missing AC:          12 issues
Missing points:       8 issues        (estimated types only)
Missing epic:         5 issues        (omitted when require_epic_link: false)
Missing assignee:     3 issues
No description:       2 issues
Too large (XL):       1 issue         (estimated types only)
Orphans (no parent):  4 of 100 scanned (omitted when nothing is above Epic)

Ready for sprint:    19 issues (40%)
```

Add the `Orphans (no parent)` line when alignment ran. Count the fetched issues
whose verdict is `orphan`. Write the count as `N of M scanned`, where M is the
number of issues that Step 1 fetched. `jira-align` counts its whole pile, so the
two numbers can differ. An orphan is not a `Missing epic` row, and the DoR
counts stay as they are. Omit the line in three cases: the project
defines no issue type above Epic, `require_epic_link` is `false`, or the
run skips the alignment check.

When alignment ran and found orphans, add the best parent candidates under the
`Orphans (no parent)` line. For the first five orphans, call
`mcp__jira-workflow__parent_candidates` with the key of the orphan. Print the
top three candidates on indented lines, each with its key, summary, and similarity.
The similarity is text similarity, not judgment. When the tool is missing or returns an
error, print one line, `Orphan candidates skipped: <reason>`, and go on. The groom
never stops for it.

Count only the criteria that the check evaluated for each issue. Epic-tier issues
are exempt from the points and epic criteria, so an epic missing points is
not a `Missing points` row. The same holds for a criterion turned off in
config. Counting a criterion nobody evaluated fills the report with gaps
nobody can close.

### Step 4 — Offer Bulk Fixes

Ask:
```
"What would you like to fix?"

○  Walk me through each gap (interactive)
○  Fix all missing points (I'll estimate them)   (omit when every scanned type is none)
○  Fix all missing AC (I'll draft them)
○  Show me the full gap list first
```

**Interactive mode**: Show one issue at a time with its current state. Draft
the fix, confirm it, write to Jira, then move to the next issue.

**Bulk points**: skip any issue whose type resolved to `none`. Nothing is
missing when that type is not estimated. Omit this option when that covers
every candidate.

For each remaining issue, show the summary and ask for a size in that
issue's own scale. Two types in one batch can use two scales, so ask in the
scale the type resolved to and never convert between them. Collect all
changes, show a summary, and confirm once. Then batch-write with
`editJiraIssue`, using the story-points field resolved per issue type above.
Write the mapped option `id` for a `type: "option"` field and the numeric value
for a `type: "number"` field.

**Bulk AC**: For each issue missing AC, read the description. Draft
acceptance criteria from the summary and description. Show the draft, allow
edits, then confirm before writing.

### Step 5 — Re-evaluate

After bulk fixes, re-run the DoR check. Show the updated readiness
percentage.

## INVEST Evaluation (textbook stance)

When `agile_stance: textbook`, apply full INVEST evaluation from
`$JW_ROOT/references/agile-practices.md`. Flag any issue that
fails more than two INVEST criteria as "needs refinement" — it needs a
dedicated grooming session.

## Reference Files

- **`$JW_ROOT/references/alignment-fetch.md`** — the alignment fetch
  recipe that Step 1 follows
- **`$JW_ROOT/references/helper-scripts.md`** — `jw-config.sh`
  and `jw-cache.sh` contracts, including exit codes
- **`$JW_ROOT/references/agile-practices.md`** — DoR checklist,
  INVEST criteria, sprint hygiene
- **`$JW_ROOT/references/issue-templates.md`** — AC and description
  format for drafting fixes
- **`$JW_ROOT/references/point-scale.md`** — T-shirt sizing for
  bulk estimation
- **`.jira-workflow.cache.json`** (project root) — cached story-points
  field per issue type; read in Step 2, self-healed on a cache miss
