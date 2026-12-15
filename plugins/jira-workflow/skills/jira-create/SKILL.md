---
name: jira-create
description: >
  This skill should be used when the user asks to "create a Jira issue",
  "make a new ticket", "open a ticket for this", "file a bug",
  "create a story for X", "I need a Jira issue for this work", or
  "write up a ticket".
version: 0.1.0
argument-hint: "[project-key] [description] [--type <issue type>] [--epic PROJ-KEY] [--parent PROJ-KEY]"
allowed-tools: ["Bash", "Read", "Write", "Edit", "ToolSearch", "mcp__jira-workflow__issue_types", "mcp__jira-workflow__similar_issues"]
---

# Jira Create Issue

Read [host instructions](../../references/hosts.md) before running this workflow.

Creates a well-structured Jira issue from a user prompt.
Resolves the project's real issue types, picks a template matching the
issue's shape, fills in all required fields, and drafts the issue for review.
Writes to Jira only after the user confirms.

## Invocation

```
/jira-workflow:jira-create
/jira-workflow:jira-create "fix the delta processor handler routing"
/jira-workflow:jira-create --type Bug "nil pointer in handler"
/jira-workflow:jira-create --type Epic --parent PROJ-100 "admin console polish"
```

Arguments:
- Optional free-text description of the work
- `--type <issue type>` — any type the target project defines. Step 1 validates
  the type and never assumes it. This argument can name a type above the Epic
  level.
- `--epic PROJ-XXXX` to link to a parent epic. `--epic` keeps its meaning for work items.
- `--parent PROJ-XXXX` names the parent of a container, which is an Epic or a type
  above it. The parent sits one level above the new type, in the same project.

## Workflow

### Step 0 — Load the Tools and the Cloud ID

In Claude Code, load the tools before the first Jira call. Send this `ToolSearch` call and the
cloud ID read in one message. See "Before the first Jira call" in
`$JW_ROOT/references/atlassian-connector.md` for the V1 names and a cache miss.

```text
ToolSearch({query: "select:mcp__jira-workflow__issue_types,mcp__jira-workflow__similar_issues,mcp__claude_ai_Atlassian_MCP__createJiraIssue,mcp__claude_ai_Atlassian_MCP__getJiraIssue,mcp__claude_ai_Atlassian_MCP__editJiraIssue,mcp__claude_ai_Atlassian_MCP__searchJiraIssuesUsingJql,mcp__claude_ai_Atlassian_MCP__executeRead,mcp__claude_ai_Atlassian_MCP__executeWrite,mcp__claude_ai_Atlassian_MCP__getAccessibleAtlassianResources"})
```

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" cloud-id get
```

Pass the printed ID as `cloudId` on every Jira call.

### Step 1 — Resolve the Project and Its Issue Type

Resolve the target project first. The project, not this skill, defines the set
of issue types, so resolve the project before you choose a type.
`resolve-project` returns the argument if the user gave one, otherwise
`default_project`. It exits 2 if the project is not in `jira_projects`:

```bash
bash "${JW_ROOT}/scripts/jw-config.sh" resolve-project [PROJ-KEY]
```

Then call `mcp__jira-workflow__issue_types` with that project and keep the
names it returns. The tool marks each type as a `sub-task` or gives its
`hierarchy level`. It reads the cache of the repo first and calls Jira only on
a miss. Pass `refresh: true` after Jira rejected a create for its issue type.

**If the tool is missing** — the mod is not loaded — call
`listJiraProjectIssueTypesMetadata` (V1: `getJiraProjectIssueTypesMetadata`; V2 detail in `$JW_ROOT/references/atlassian-connector.md`) for the project
yourself. That call is read-only and its reply is small, so write no cache
from it. Keep the names it returns.

Narrow the list before you use it:

- Drop entries that are a `sub-task` (`subtask: true` in the connector reply)
  unless the user explicitly asked for a subtask.
- Drop entries above the Epic level from the inferred list. Portfolio levels,
  such as Program, Project, and Strategic Initiative, are not what a plain
  `jira-create` invocation means. Keep a type above the Epic level
  when the user names it with `--type`, because the user asked for it.

Now infer the *intent* from `--type` or from the description's keywords:

| Intent        | Keywords                                 |
| ------------- | ---------------------------------------- |
| defect        | "fix", "broken", "nil pointer", "error"  |
| investigation | "investigate", "research", "spike"       |
| feature       | "feature", "add", "implement", "support" |
| initiative    | "initiative", "phase", "milestone"       |

Map that intent onto a name that appears in the list. **Do not assume
Story, Bug, Task and Epic exist.** Type sets vary widely: an investigation is
`Task` in one project and `Discovery` in another, and plenty of projects
define neither. `createJiraIssue` rejects a type the project has not defined,
so this mapping is a correctness step, not a nicety.

- Exactly one plausible match → use it, and name it in the draft so the user
  can see which type you chose.
- Several plausible matches, or none → show the project's real type list and
  ask via picker.
- The user passed `--type X` but X is not in the list → say so, show the list,
  and ask. Never silently substitute a different type for one the user named.
- `--type X` names a type above the Epic level that the project defines → keep it.
  Name it in the draft, as for any named type. The user confirms it in Step 4.

**If you cannot fetch the type list** — no Atlassian connection, a
permissions error, or an empty response — do not stall. Do not quietly
assume the four common names are present. Fall back to the inferred name. Say
in the draft that you could not verify the project's type set, and let the
user correct it at the Step 4 confirmation. A create that Jira rejects is a
recoverable error. A create that Jira files silently under the wrong type is not.

### Step 2 — Gather Context

Collect context to pre-fill the template:
- Current branch name and any project key in it
- Modified files (`git diff --name-only HEAD`)
- Recent commit messages on the branch

### Step 3 — Draft the Issue

Apply the correct template from
`$JW_ROOT/references/issue-templates.md`. A work item uses the template
of its shape. A container uses the template of its level:

- Strategic Initiative: "Strategic Initiative Format"
- Program: "Program Format"
- Project: "Project Format"
- Epic: "Epic Format"

When a site names a level differently, use the template of the same level. A
container draft carries a `Parent:` line in place of the `Epic:` line.

**Story draft example:**
```
Type: Story
Project: {project}
Summary: Fix payment processor routing for incoming events

Description:
As a platform operator,
I want the payment processor to correctly route incoming events,
so that downstream actions are triggered without manual intervention.

## Acceptance Criteria

1. Given a valid incoming event, when the processor receives it, then the
   downstream action is triggered within 30 seconds.
2. Given an invalid event payload, when the processor receives it, then
   the error is logged and the event is not retried.

## Notes
See services/payment-processor/ for relevant code.

Story Points: M
Epic: [needs linking]
Assignee: user@example.com
```

Apply Jira formatting. Use plain prose with markdown-style structure
(`-` bullets, `**bold**`, `[text](url)` links, fenced code blocks). The
Atlassian MCP renders this correctly in Jira.

The scale is per issue type. Read it after you choose the type and before you
draft. Under `none` the draft carries no `Story Points:` line. This type is
not estimated, so propose no size and ask for nothing.
Propose the size on the resolved scale. Under `tshirt`, the size is a label
from `XS` to `XL`. Under `fibonacci`, it is one of 1, 2, 3, 5, 8, 13, and 21.
Under `linear`, it is a whole number from 1 to 10. The example above uses `tshirt`.

```bash
bash "${JW_ROOT}/scripts/jw-config.sh" points-scale <issue type> <project>
```

Keep the draft tight:
- Target a body under 2000 characters total.
- Cap Acceptance Criteria at 3–5 items. Pick only the criteria that gate the
  work, not every edge case. Put extra edge cases in a grooming follow-up
  or a sub-issue.
- Keep Notes to one short paragraph or a few bullets, not a discussion.

### Step 4 — Confirm

**Settle the parent of a container.** A container is an Epic or a type above it.
Its parent sits one level above the new type, in the same project. The highest
type needs no parent, and neither does a type at or above the anchor level. Read
the anchor with `jw-config.sh hierarchy`, under `anchor_type`. A `null` anchor
means the highest type in the project.

Take the parent from `--parent PROJ-XXXX`. When the user gave none, ask for it.
Never guess a parent from the summary or from the branch. The user may name none.
In that case, say that the issue will report as an orphan, and go on.

When the user passes `--epic` for a container, say that
a container takes `--parent`, and ask for the parent.
Never read the `--epic` value as the parent.

Read the parent with `getJiraIssue`, then check two
things:

- Its type sits one level above the new type's level. Compare the `hierarchyLevel`
  values from Step 1. When the parent sits at another level, warn and name the
  level that the link skips, such as "this parent skips the Project level". The
  user may keep the parent. When Step 1 fetched no type list, skip this check
  and say so in the draft.
- It belongs to the same project. A parent in another project draws a warning,
  and the user may keep the parent.

Show the parent in the draft, as `Parent: PROJ-XXXX (Program)`.

**Look for a similar issue.** Before you show the draft, call
`mcp__jira-workflow__similar_issues` with the drafted summary alone as `text`. Never
pass the description. The tool keeps the 24 rarest terms of its query, so a long text
lowers every score. The mirror covers every project of the repo, so one call
searches them all. The default scope holds open issues and issues done in the last
90 days.

- When the tool prints issues at or above its threshold, show at most three of them.
  Print the key, the status, and the summary of each. For a done issue, say when it
  closed, as `closed N days ago`. Then ask one question with three answers:
  use one of them, link the new issue to one, or create anyway.
  The check never stops the create.
  - "Use one of them" ends this skill with that key.
  - "Link the new issue to one" goes on. After Step 6 creates the issue, link the two
    with `createJiraIssueLink` (V1: `createIssueLink`). Offer the link types from
    `listJiraIssueLinkTypes` (V1: `getIssueLinkTypes`), and let the user pick one.
  - "Create anyway" goes on to the draft.
- Below the threshold, print the first `Mirror` line of the tool, and go on.
- When the tool is missing or returns an error, print
  `Similar-issue check skipped: <reason>`. The skill goes on, because the check is a
  help and never a gate.

Display the full draft and ask:
```
"Ready to create this issue in Jira?"

○  Create it as shown
○  Edit the description first
○  Change the issue type
○  Cancel
```

If the user picks "Edit description first", accept free-text input and update
the draft.

### Step 5 — Resolve the Story Points Field

**Skip this whole step when `points_scale` is `none`** (read in Step 3).
Nothing is estimated, so resolve no field and write no value. Go straight to
Step 6 and omit the points field from the payload.

Resolve the field for the project and issue type from Step 1:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" points-field get <project> <issue type>
```

**Exit 0:** use the returned `field_id` to write story points in Step 6.
- `type: "number"`: write the number.
- `type: "option"`: match the size to the entry in `values` and write that
  entry's `id`, not the label.

The scale and the field type must agree: `tshirt` needs a `type: "option"`
field, and a numeric scale needs `type: "number"`. When they disagree, do not
convert. Create the issue without points, and tell the user to set a per-type
scale. See `$JW_ROOT/references/point-scale.md`.

**Exit 1:** fall back to guessing. Try `customfield_10016`,
`customfield_10028`, or `story_points` (confirm with
`getJiraIssueTypeMetaWithFields` if available). Once a field succeeds, record
it. Omit `values` for a `number` field. Recording the field makes the guess a
one-time cost per issue type per project.

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" points-field put <project> <issue type> '{"field_id":"...","field_name":"...","type":"number"}'
```

### Step 6 — Write to Jira

Call `createJiraIssue` with:
- `cloudId`: the site ID from Step 0
- `projectKey`: the project resolved in Step 1
- `issueType` (V1 connector: `issueTypeName`): the type resolved in Step 1 — a name from that project's
  own list, exactly as Jira reported it. When the mod is loaded, a guard
  denies a name that the project lacks and lists the valid names. Choose from
  that list and call again. Never retry with a name from memory
- `summary`: from draft
- `description`: markdown-style prose body (per the formatting rules above)
- The story-points field resolved in Step 5: the size as a number, or the
  matching option id for a `type: "option"` field. Omit this field entirely
  under `points_scale: none`
- The parent of a container, when Step 4 settled one. Write it through
  the `parent` argument of the call, as the key from the draft. When Jira rejects
  the parent, show the error and offer a fallback: create the issue without the
  parent, then link it with
  `editJiraIssue`, `fields: {"parent": {"key": "<KEY>"}}`.
  Never retry the create with a different parent on your own.
- The epic link, when the user gives one. Resolve the field first:

  ```bash
  bash "${JW_ROOT}/scripts/jw-cache.sh" field get <project> <issue type> epic_link
  ```

  On exit 0 write the returned `field_id`. It is often `parent`, which this
  call takes directly. A `field_id` of `null` means no field on this type
  carries an epic link: say so and create the issue without one.

  On exit 1 confirm with `getJiraIssueTypeMetaWithFields`, checking
  `customfield_10014`, `customfield_10008`, then `parent`. Record what
  matched with `field put`, or `'{"field_id":null}'` when nothing did.

### Step 7 — Post-Creation

After you create the issue, and when the user chose to link a similar issue in
Step 4, link the two now.

1. Read the issue back with `getJiraIssue` on the
   new key, passing `fields: ["status", "<sprint field id>"]`, and report its
   actual `status` and sprint field. The `fields` argument makes the
   read-back work. A default call returns no custom field, so the sprint
   reads as empty for every issue. The check then reports "no sprint" every
   time, including when automation added one.

   Use `getJiraIssue`, never JQL. The search index lags writes by seconds, so
   `searchJiraIssuesUsingJql` can report a stale or empty sprint for an issue
   that already has one. Resolve the sprint field id from the cache rather
   than rediscovering it:

   ```bash
   bash "${JW_ROOT}/scripts/jw-cache.sh" sprint-field get <project>
   ```

   On a cache miss, follow the sprint-field discovery steps in
   `references/helper-scripts.md`, or skip the sprint half of the read-back
   and say so. Do not report "no sprint" from a field you never resolved.

   Say plainly what the read-back found, and **flag any difference from the
   draft**. Project automation can set both fields at creation: an issue
   created with no sprint can land in the active sprint anyway. The automation
   acts inconsistently, and sibling issues created a minute apart can differ.
   A silent addition to a running sprint is not cosmetic. It changes what the
   board reports and what sprint review counts. The person who created the
   issue must see it now, not at review.

2. Print the new issue key and URL.
3. Offer to run `jira-start PROJ-XXXX` to begin work now.
4. Read the stance with `jw-config.sh get agile_stance <project>`. If you linked
   no epic and the stance is `textbook`, warn that the issue needs an epic
   before it can enter a sprint. Skip the warning when the epic criterion is off:

   ```bash
   bash "${JW_ROOT}/scripts/jw-config.sh" get require_epic_link <project>
   ```

   On `false`, skip the warning. The project does not track an epic layer,
   so the warning would name a gap that can never close.

## Reference Files

- **`$JW_ROOT/references/helper-scripts.md`** — `jw-config.sh`
  and `jw-cache.sh` contracts, including exit codes
- **`$JW_ROOT/references/issue-templates.md`** — templates by
  issue shape and Jira formatting rules
- **`$JW_ROOT/references/agile-practices.md`** — DoR checklist,
  INVEST criteria
- **`$JW_ROOT/references/point-scale.md`** — T-shirt sizing guide
- **`$JW_ROOT/references/conventions.md`** — Issue hierarchy,
  Jira formatting rules
- **`$JW_ROOT/references/hierarchy.md`** — the levels above the Epic and
  their definitions, for a container's parent
- **`.jira-workflow.cache.json`** (project root) — cached story-points
  field per issue type; read in Step 5, written on a cache miss. Also the
  cached sprint field per project, read in Step 7's read-back
