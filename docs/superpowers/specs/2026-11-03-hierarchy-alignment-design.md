# jira-workflow: Hierarchy Alignment — Design

## Problem

A Jira Premium site can define issue types above Epic. The target site defines
three: Project, Program, and Strategic Initiative. Jira reports them as
hierarchy levels 2, 3, and 4, with Epic at level 1 and Story, Bug, and the like
at level 0.

jira-workflow stops at Epic. The DoR check treats every `hierarchyLevel` above 0
as "epic-tier" and exempts it from the points and epic-link criteria.
`jira-done` walks one hop up the parent chain to close an Epic. No skill reads
the levels above that.

Two costs follow:

- **No signal for what matters.** A developer facing a backlog cannot tell which
  issues serve the most important goals. Jira priority does not help: nearly
  every Project and Epic on the target site carries the default value.
- **Silent drift.** Epics float with no Project. Projects float with no
  Program. Some sit under a parent that is Done or has not started. Nobody sees
  this until a review.

The information that says what matters is prose. It sits in the descriptions
and comments of the higher-level issues. No Jira field encodes it.

## Goals

1. Rank and label a developer's own assigned issues and the sprint candidates by
   how well each one aligns with the goals above it.
2. Flag drift: an issue with no parent, a chain that stops below the top, an
   ancestor that is Done or not started, and ancestor text that excludes the
   work.
3. Give every teammate the same answer for the same Jira state.
4. Ship one reference document per issue type, plus templates for the container
   types. Each says when to use the type and what the issue must contain.
5. Never hide work. The output lists every input issue.

## Non-goals

- No new Jira issue types. Site administrators own the type set.
- No cross-project parents. The hierarchy lives inside one Jira project. A
  parent in another project is reported as `external` and not judged.
- No Jira write without the user's confirmation of that write.
- No change to Jira priority, rank, or status.
- No replacement for Jira Plans or portfolio reporting.
- No Story-level quality judgment. The DoR check owns that.

## Anti-goals

The feature has failed, even if it works, when any of these happens:

- A wrong verdict buries important work.
- Two teammates get different answers for the same issue.
- Organization-specific wording lands in this public repository.

## Decisions

The maintainer decided these. They are not open.

- **The pile.** The skill works on the developer's own assigned open issues and
  on the sprint candidates. On the target site that is tens of assigned issues
  and a few hundred candidates, so the design judges containers, not issues.
- **One Jira project holds every level.** The team creates its own Programs and
  Strategic Initiatives in that project. The plugin does not follow parents into
  other projects.
- **Same answer for everyone.** See "The same-answer guarantee".
- **Never hide.** A wrong verdict that hides something important is the worst
  failure. See "Never-hide rules".
- **Templates and reference documents** exist for each issue type. They state
  when to use the type and what information it needs.
- **The definitions.** The team adopts these as its standard. They are the
  plugin's generic defaults too, and a repository can override them.

| Type                 | Answers                                         | Ends when                                   |
| -------------------- | ----------------------------------------------- | ------------------------------------------- |
| Strategic Initiative | Why we invest. Has an owner and a go/no-go.      | The objective is met or dropped             |
| Program              | Which long-running outcome, measured by KPIs     | The KPI target is met or it stops mattering |
| Project              | One delivery milestone with a deliverable, a date | It ships                                    |
| Epic                 | One capability, multi-sprint, one lead           | Its issues are done                         |

When the type is unclear, use the lower one. The Strategic Initiative row is the
maintainer's acceptance of a proposed definition. The source material did not
define that type.

## Design

### Hierarchy model

The structure comes from `issuetype.hierarchyLevel` in the issue data. A
"container" is any issue with a level above 0. The code never infers structure
from a type name. Type names appear in output, in documents, and as keys in
configuration, where a person declares them on purpose.

A parent sits at a higher level than its child. On the target site the chain is
adjacent: an Epic's parent is a Project. The script does not assume this. It
reports `skips_level` when a parent is more than one level up.

### Two layers

| Layer      | What it does                                                          | Runs as            | Same for everyone |
| ---------- | --------------------------------------------------------------------- | ------------------ | ----------------- |
| Mechanical | Walks the chain, reads status and priority, extracts template sections, applies the hard-signal rules, computes the order | `jw-align.sh`, jq | Yes, by construction |
| Judgment   | Suggests a parent for an orphan. Checks work against an explicit out-of-scope line. | `jira-align` skill | No. Output is labeled a suggestion and is never stored. |

The split follows the DoR script. A rule that is mechanical belongs in a tested
script, not in a model's reading.

### Mechanical layer: `jw-align.sh`

The script makes no Jira call and never writes the cache. The calling skill
fetches the data and pipes it in, as it does for `jw-dor.sh`.

**Input.** One JSON object:

- `issues`: the pile, as a compact projection. Each entry carries `key` and
  `fields`: `summary`, `status` (with `statusCategory`), `issuetype` (`name`,
  `hierarchyLevel`), `priority`, `assignee` (display only), `parent` (the nested
  object Jira returns, trimmed to `key`, `issuetype`, `status`, and `priority`),
  `duedate`, and `issuelinks`. The script never reads a pile issue's
  description.
- `ancestors`: every container ancestor inside the project, with `description`
  and `updated` added. The nested `parent` object does not carry the
  description or the next parent, so the skill fetches ancestors level by level.
- `types`: the project's issue types with `hierarchyLevel`, from
  `getJiraProjectIssueTypesMetadata`. The script uses it to find the highest
  level the project defines.

The script accepts the wrapped `getJiraIssue` and search responses the DoR
script accepts. `--today <date>` pins the clock for the due-soon rule. The
default is the system date. Tests always pass it.

**How the data reaches the script.** A shell script cannot call an MCP tool, so
the skill re-types the projection into the script's input. That costs output
tokens and risks a dropped issue. Three rules limit the risk:

- The projection is compact: about one short JSON line per issue.
- A run takes at most 150 pile issues. Above that, the skill asks the user to
  narrow the pile. `jira-sprint-plan` already bounds candidates at 50, so the
  assigned issues plus the candidates fit.
- The script checks its input. `--expect <n>` makes it exit 3 when the issue
  count differs from the count the search reported. It also exits 3, and lists
  the keys, when a parent key has no entry in `ancestors` or `issues`. The skill
  fetches the missing keys and runs again.

**Output.** One JSON report with these parts:

- `issues[]`, one entry per input issue, exactly once. Each entry has `key`,
  `summary`, `issue_type`, `chain[]` (key, type, level, status category,
  priority), `chain_top_level`, `verdict`, `flags[]`, `hard_signals[]`,
  `sort_key`, and `order`.
- `cards{}`, one entry per container ancestor: type, level, status, priority,
  `updated`, `sections{}` holding the verbatim text of each template section
  found, and `missing[]`.
- `summary`: counts per verdict and per flag, and `count_in`, which equals the
  number of input issues.

**Verdicts.** Each issue gets one verdict. The first rule that matches wins:

1. `intake`: the type is in `intake_types`. Intake work is never parented, so it
   is never an orphan.
2. `anchor`: the issue's own level is at or above `anchor_level`. It tops its
   own chain and needs no parent.
3. `orphan`: the issue has no parent.
4. `external`: the issue's first parent is in a different Jira project.
5. `stale`: an ancestor is in the Done status category and the issue is not.
   An external ancestor counts, by the status in its nested object.
6. `partial`: the chain stops below `anchor_level`.
7. `aligned`: none of the above.

`anchor_level` defaults to the highest level in `types`. A site that wants
Programs to count as the anchor sets it.

**Where the chain leaves the project.** The script follows `parent` only inside
the issue's project. When a later hop points at another project, the chain ends
at that parent. The script adds it to `chain` with `external: true`, using only
the level, status, and priority in the nested parent object. It makes no card
for it, raises `chain_leaves_project`, and counts its level in
`chain_top_level`. The verdict then comes from rules 5 to 7.

**When the feature applies.** The skill applies when `types` holds a level of 2
or more, which is a container above Epic. Otherwise it says the project defines
nothing above Epic and stops. The warnings in `jira-start` and `jira-groom` also
stay silent when `require_epic_link` is false for the project, because the DoR
check already accepts an unparented issue there.

**Flags** carry the secondary facts and never change the verdict:
`ancestor_not_started` (an ancestor is in the To Do category while the issue is
In Progress), `ancestor_card_incomplete` (lists the missing sections),
`ancestor_has_out_of_scope_text`, `chain_leaves_project`, and `skips_level`.

**Cards.** The script extracts template sections from each ancestor
description. A heading, a bold line, or a plain line counts as a section label
only when it owns its whole line, as in `jw-dor.jq`. Section keys and the
heading aliases that map to them:

| Key            | Accepted headings                                          |
| -------------- | ---------------------------------------------------------- |
| `purpose`      | Purpose, Objective, Motivation, Problem, Why, Deliverable  |
| `kpis`         | KPIs, Success Metrics, Key Outcomes, Outcomes              |
| `in_scope`     | Scope, In scope                                            |
| `out_of_scope` | Out of scope, Not in scope, Not doing, Non-goals           |
| `decisions`    | Decisions, Key Decisions                                   |
| `ends_when`    | Ends when, Definition of Done, Exit criteria               |

The aliases let existing issues count without a rewrite. The script copies
section text verbatim. It never summarizes, so every teammate reads the same
card.

**Section boundaries.** A section starts at a label line that matches an alias
and owns its whole line. It ends at the next markdown heading or the next line
that matches any alias. A heading the table does not know, such as Owner, ends
the section before it and starts a block the script drops. A section with no
text before its boundary counts as missing. Two sections with the same key join
in document order. That handles the Epic template: its `Scope` heading and the
nested `In scope:` and `Out of scope:` labels. The empty `Scope` section adds
nothing, and the nested labels supply the text. The label must own its line, so
`Out of scope: text` on one line does not count in v1. The templates put each
label on its own line.

**Hard signals.** An issue with a hard signal sorts before every other issue.
The signals are a priority in `hard_signals.priorities`, a type in
`hard_signals.types`, a due date within `due_soon_days`, and an open issue
that this issue blocks. A link counts when its type's outward phrase is in
`hard_signals.blocks_phrases` and the linked issue is not Done. Alignment never
demotes such an issue.

**Order.** Sort keys, in turn: has a hard signal; verdict group (`aligned`,
`anchor`, `partial`, `stale`, `external`, `intake`, `orphan`); the anchor
ancestor's priority; the anchor ancestor's status (In Progress before To Do);
the issue's own priority; the key, as a stable tie-break.

- The anchor ancestor is the highest ancestor in `chain`. An issue with no
  ancestor, such as an orphan, ranks after those that have one and sorts on its
  own priority.
- Priority names are site-defined, so `hierarchy.priority_order` lists them from
  most to least urgent. A name outside the list sorts after the listed names, by
  name.
- `sort_key` is a string that depends only on one issue and the configuration.
  `order` is the rank of that string within the input, so the same pile gives
  the same ranks.

The order is a suggestion. The report prints the attention list before the
ranked list. The attention list holds every issue with the verdict `partial`,
`stale`, `external`, or `orphan`, and every issue with a `conflict` or `can't
tell` result. A low group position never hides an issue.

### Judgment layer: the `jira-align` skill

The skill name is a placeholder the builder may change.

1. **Choose the pile.** Default: the developer's open assigned issues plus the
   sprint candidates, using the same candidate query as `jira-sprint-plan`.
   Arguments narrow it to one issue, one epic, `--mine`, or `--candidates`.
2. **Fetch.** Fetch the pile with the field list from `jw-dor.sh fields` plus
   `parent`, `duedate`, and `issuelinks`. Then fetch the ancestors with one JQL
   query per level, `key in (...)`, in markdown, chunked to the query limit.
   Fetch the project's types once.
3. **Run the script.** Re-type the compact projection into
   `jw-align.sh check --expect <total>`, where the total is the count the search
   reported. On exit 3, fetch what the script names and run again.
4. **Judge, within strict limits.**
   - Group the pile by nearest container. Read each container once, not each
     issue.
   - For an orphan, suggest a parent one level up. Fetch the open containers at
     that level in the project, newest-updated first, at most 50, with their
     summaries. Shortlist at most five by summary, read their descriptions, and
     suggest one with quotes. Say so when none fits.
   - Where a card has out-of-scope text, check the issue against it. Say
     `conflict` only when one quoted out-of-scope line plainly covers the
     issue. Otherwise say `can't tell`.
   - The skill may read ancestor comments here. The script never does.
   - A judgment never changes a mechanical verdict.
5. **Print.** The attention list first: `stale`, `orphan`, `partial`,
   `external`, `conflict`, `can't tell`. Then the ranked list, each row with its
   chain.
6. **Offer the write.** For each suggestion the user accepts, draft the parent
   change and confirm it, as the plugin does for every Jira write. Set it with
   `editJiraIssue`. Then record it with `jw-cache.sh issue set-parent`, because
   `jira-done` reads a cached `parent: null` as settled. Re-run for that issue
   afterward.

### The same-answer guarantee

- The script is a pure function of the Jira data, the configuration, and
  `--today`. Ties break on the issue key.
- v1 keeps no local cache of cards. Ancestors are few and each level costs one
  query, so the script reads them live. A per-user cache of distilled text would
  let two teammates drift apart.
- Judgment output is never stored. When a person accepts a suggestion, the skill
  writes a Jira parent link. Jira then carries the answer for everyone, and the
  number of judgment calls shrinks.
- `hierarchy.*` settings come from the shared `.jira-workflow.json` only. A
  local override would break the guarantee. `jw-config.sh` may need a
  shared-only read for these keys. Hooks already read the shared file this way.

### Never-hide rules

Each rule has a test.

1. The report holds every input issue exactly once.
2. A hard-signal issue sorts before every issue without one.
3. `conflict` requires a quoted out-of-scope line and the ancestor's key. Without
   both, the answer is `can't tell`.
4. Silence in ancestor text never lowers an issue's order. Missing sections raise
   `ancestor_card_incomplete` and nothing else.
5. Every judgment carries a quote and its source key.
6. A flag adds information. It never removes an issue from a list.

### Templates and reference documents

**Reference documents.** One file per issue type in `references/issue-types/`:
Strategic Initiative, Program, Project, Epic, Story, Bug, Discovery,
Operations, Support, Incident, Vulnerability, and Sub-task. Each uses the same
headings: Use when, Do not use when, Scale and duration, Owner, Required
content, Parent and children, Ends when, Examples, Common mistakes. A short
`references/hierarchy.md` holds the decision list for "which type is this?" and
the definitions table above. The four hierarchy types take their content from
the definitions above. The other eight have no agreed definition yet. The
builder drafts them from the site's own type descriptions and from general
practice, and marks each draft for the maintainer's review.

**Templates.** Add Strategic Initiative, Program, and Project templates to
`references/issue-templates.md`, beside the Epic one. Their headings are the
section labels in the alias table, so the template is the contract the script
checks. Defaults:

| Level                | Required sections                                        |
| -------------------- | -------------------------------------------------------- |
| Strategic Initiative | purpose, kpis, out_of_scope, decisions                   |
| Program              | purpose, kpis, in_scope, out_of_scope, decisions         |
| Project              | purpose, in_scope, out_of_scope, ends_when               |
| Epic                 | purpose                                                  |
| Any other container  | purpose                                                  |

Owners and dates live in Jira fields, not in sections. A Strategic Initiative's
owner is its assignee, and its go/no-go goes under `decisions`. A Project's
deliverable goes under `purpose`, where `Deliverable` is an accepted heading,
and its dates go in the date fields.

The templates tell authors to record scope changes in the description, not only
in a comment, because the script reads descriptions.

**Organization-specific text.** This repository is public, so the shipped
documents stay generic. A consuming repository sets `type_guide_dir`, a path
relative to its root. A file there with the same name as a shipped document
replaces it. Skills that point a user at a type guide resolve the override
first.

### Configuration

All keys live in `.jira-workflow.json`. Defaults make an unconfigured repository
work. `jw-config.sh` resolves them, and a bad file exits 2 as it does today.

| Key                                   | Default                                   | Effect                                              |
| ------------------------------------- | ----------------------------------------- | --------------------------------------------------- |
| `hierarchy.anchor_level`              | highest level in the project's types      | Level at which a chain counts as anchored           |
| `hierarchy.required_sections`         | the table above                           | Required sections per type name                     |
| `hierarchy.hard_signals.priorities`   | `["Highest"]`                             | Priorities that never demote                        |
| `hierarchy.hard_signals.types`        | `["Incident"]`                            | Types that never demote                             |
| `hierarchy.hard_signals.due_soon_days`| `7`                                       | Due-date window                                     |
| `hierarchy.hard_signals.blocks_phrases`| `["blocks"]`                             | Outward link phrases that mean "this issue blocks"  |
| `hierarchy.priority_order`            | `["Highest","High","Medium","Low","Lowest"]` | Priority names, most urgent first                |
| `hierarchy.intake_types`              | `["Support", "Incident"]`                 | Types never judged for parentage                    |
| `type_guide_dir`                      | unset                                     | Directory of type guides that override the shipped ones |

Hooks do not read these keys.

### Integration with existing skills

- `jira-sprint-plan`: show each candidate's verdict and chain. Add the
  attention list to "Risks / call-outs". Use `order` as a hint, never a filter.
- `jira-groom`: add `--missing parent` and report orphan counts.
- `jira-start`: warn on `orphan`, `stale`, and `external`. Never block, under any
  stance, because blocking would hide work.
- `jira-create`: for a container type, use the template and set the parent at
  the next level up, in the same project. Warn on a parent in another project.
- DoR check: the epic-tier exemption stays. This feature does not touch it.
- `jira-done`: the one-hop walk stays. A longer walk is out of scope for v1.

## Staging

Each stage is useful alone and ships as its own commit with a version bump.

1. **Documents.** The type guides, the hierarchy reference, the templates, the
   configuration keys, and the `conventions.md` hierarchy section. No code.
2. **The script.** `jw-align.sh`, `jw-align.jq`, fixtures, and a hermetic test
   suite, built test-first.
3. **The skill.** `jira-align`, with its judgment rules and the confirm-and-link
   flow.
4. **Wiring.** `jira-sprint-plan`, `jira-groom`, `jira-start`, `jira-create`,
   the README, and the repository `CLAUDE.md`.

## Constraints

- Bash 3.2 and jq 1.6 built-ins only. No `trim`, `abs`, or `pick`.
- Tests are hermetic and run under `/bin/bash`.
- Bump `plugin.json` and the matching `marketplace.json` entry together in
  every commit that changes plugin files.
- Prose follows Simplified Technical English.
- No organization names, internal links, or ticket keys in this repository's
  files, fixtures, or commit messages. Fixtures use invented keys.
- Skills that call these scripts need `Bash` in `allowed-tools`.

## Testing

- **Script.** One fixture per verdict, flag, and card case. Every heading alias.
  Required-section checks per type. Section boundaries, including nested labels
  and empty sections. A chain that leaves the project. Order tests: hard signals
  first, group order, stable tie-break. The wrapped-response shape. Bad input
  exits 2. An `--expect` mismatch and a missing ancestor each exit 3.
- **Determinism.** The same input twice gives identical bytes. Shuffling the
  input order gives the same `order` values.
- **Never-hide.** The input count equals the output count. A hard-signal issue
  never sorts below an issue without one. Removing every out-of-scope section
  never lowers an order.
- **Skill.** Pressure scenarios in the repository's skill-test format, covering
  the "conflict needs a quote" rule and the confirm-before-write rule.
- **Live smoke.** One read-only run against a real hierarchy. Keep the output
  out of the repository.

## Left to the builder

- Names: the skill, the script, the report's field spellings.
- JQL chunking and the exact fetch sequence.
- Report layout and wording.
- Whether `jw-config.sh` gains a shared-only read or the script reads the shared
  file itself.
- How `skips_level` and `external` render.
- Fixture design.

## My calls

The maintainer should check these. Each is a default I chose, not a decision
the maintainer made.

- The ordering rules, including that orphans sort last but appear first in the
  attention list.
- No local cache in v1.
- The script reads descriptions only. Comments reach only the judgment layer.
- Default intake types are Support and Incident. Default hard-signal types are
  Incident.
- `external` parents are reported, not judged.
- `hierarchy.*` reads from the shared file only.
- `jira-start` warns and never blocks.
- The Strategic Initiative definition.
- Input handling: a compact projection, a cap of 150 pile issues, and the
  `--expect` check.
- The `anchor` verdict, and silence where nothing sits above Epic or
  `require_epic_link` is false.
- The default `anchor_level` is the highest level. A chain that ends at a
  Program therefore reads `partial` until a Strategic Initiative sits above it.
  The maintainer may prefer Program as the default anchor.
- A chain that leaves the project mid-chain ends there, with a flag.
- The strict section rule: a label must own its line.
- Orphan suggestions draw on up to 50 open containers one level up.
- The default priority order, Highest to Lowest, and the default blocks phrase.
- Writing the new parent to the cache after a confirmed edit.
- Drafts of the eight type guides that have no agreed definition.

## Risks

- **Template adoption.** Most existing container issues lack the template
  headings. Early reports will show many `ancestor_card_incomplete` flags. This
  is expected. The report must say so and must not treat missing text as a
  conflict.
- **Missing `hierarchyLevel`.** Some responses omit it. The script falls back to
  the type name `Epic` for level 1, as the DoR check does, and otherwise treats
  the issue as level 0.
- **Large piles.** A few hundred candidates is fine. A pile of thousands needs
  chunked ancestor queries and may hit rate limits.
- **Level numbers differ between sources.** Read levels from the metadata at run
  time. Never hard-code them.
- **Older cross-project parents.** Existing Projects that point at a Program in
  another project show as `external`. This is accepted.
- **Re-typing.** The skill re-types data into the script, as `jira-groom`'s
  design already warns. The compact projection, the cap, and the `--expect` and
  missing-ancestor checks catch a dropped issue. They cannot catch an altered
  field. The DoR check carries the same risk for one issue.
