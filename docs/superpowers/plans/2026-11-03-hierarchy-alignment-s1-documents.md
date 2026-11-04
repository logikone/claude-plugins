# Hierarchy Alignment, Stage 1: Documents — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the reference documents, container templates, and configuration docs that hierarchy alignment needs. No code changes.

**Architecture:** One guide per issue type in `references/issue-types/`. A short `references/hierarchy.md` indexes the guides and holds the shared definitions and section tables. Three container templates join `issue-templates.md`. A hermetic shell test pins the guide structure, because skills and the `type_guide_dir` override depend on it.

**Tech Stack:** Markdown, Bash 3.2 test script, the repository CI scripts.

**Spec:** `docs/superpowers/specs/2026-11-03-hierarchy-alignment-design.md`. This plan implements its Stage 1. Stages 2 to 4 each get their own plan, because the script's real interfaces shape the skill plan.

## Global Constraints

- Prose follows Simplified Technical English. Run `~/.claude/skills/ste/scripts/ste-lint.pl --no-advisory <files>`.
- No organization names, internal links, or ticket keys in this repository's files or commit messages. Examples use invented names and keys with the prefix `PROJ`.
- Never hard-code level numbers. Read levels from the metadata at run time. No document states a numeric level.
- Bump `plugin.json` and the matching `marketplace.json` entry together in every commit that changes plugin files. This stage ships as one commit with one bump, 0.16.0. Tasks 1 and 2 leave their files uncommitted, and Task 3 commits them all. The ADR change is the one exception. It commits first and alone, because it changes no plugin file.
- No git push. No Co-Authored-By footer in commit messages.
- Each guide has the same nine headings, in this order. They are: Use when, Do not use when, Scale and duration, Owner, Required content, Parent and children, Ends when, Examples, and Common mistakes.
- The definitions table, the required-section table, and the heading-alias table below are the spec's exact values. Copy them verbatim.

| Type                 | Answers                                           | Ends when                                   |
| -------------------- | ------------------------------------------------- | ------------------------------------------- |
| Strategic Initiative | Why we invest. Has an owner and a go/no-go.       | The objective is met or dropped             |
| Program              | Which long-running outcome, measured by KPIs      | The KPI target is met or it stops mattering |
| Project              | One delivery milestone with a deliverable, a date | It ships                                    |
| Epic                 | One capability, multi-sprint, one lead            | Its issues are done                         |

| Key            | Accepted headings                                         |
| -------------- | --------------------------------------------------------- |
| `purpose`      | Purpose, Objective, Motivation, Problem, Why, Deliverable |
| `kpis`         | KPIs, Success Metrics, Key Outcomes, Outcomes             |
| `in_scope`     | Scope, In scope                                           |
| `out_of_scope` | Out of scope, Not in scope, Not doing, Non-goals          |
| `decisions`    | Decisions, Key Decisions                                  |
| `ends_when`    | Ends when, Definition of Done, Exit criteria              |

| Level                | Required sections                                |
| -------------------- | ------------------------------------------------ |
| Strategic Initiative | purpose, kpis, out_of_scope, decisions           |
| Program              | purpose, kpis, in_scope, out_of_scope, decisions |
| Project              | purpose, in_scope, out_of_scope, ends_when       |
| Epic                 | purpose                                          |
| Any other container  | purpose                                          |

## Review Focus

Each line names an input the spec implies and no executable test covers. A reviewer checks it by reading, or by the one-off command named in the task.

- A type with no guide, such as a site that renames Sub-task to Subtask. `hierarchy.md` says what to read instead. Task 2.
- A site that defines nothing above Epic. The Strategic Initiative, Program, and Project guides say they apply only where the site defines the type. Task 1.
- An author who edits a template heading, for example writes "Goal" for Purpose. `hierarchy.md` lists the accepted headings and says the check drops any other heading. Task 2.
- A team that sets `hierarchy.*` keys before the `jira-align` skill exists. The settings doc says the keys take effect with that skill and are harmless until then. Task 3.
- Leaked organization wording or a hard-coded level number. A one-off grep in Tasks 1 and 3. It stays out of the repository, because a string grep makes a poor permanent test.

---

### Task 1: Issue type guides and the guide structure test

**Files:**
- Create: `plugins/jira-workflow/scripts/tests/issue-type-guides-test.sh`
- Create: `plugins/jira-workflow/references/issue-types/{strategic-initiative,program,project,epic,story,bug,discovery,operations,support,incident,vulnerability,sub-task}.md`
- Modify: `docs/adr/0004-alignment-judgment-is-advisory-and-unstored.md` (frontmatter)

**Interfaces:**
- Produces: the guide file names. A guide's file name is its type name in lowercase with spaces replaced by hyphens. Task 2 links every one of them. Stage 3 resolves a guide by that rule.
- Produces: the test script, which Task 2 extends.

- [ ] **Step 1: Accept ADR 0004.** Change `status: proposed` to `status: accepted` in its frontmatter. The maintainer approved the design. Commit only that file: `docs(adr): accept ADR 0004`. No version bump, because no plugin file changes.

- [ ] **Step 2: Write the failing test** in `issue-type-guides-test.sh`. Use the harness of `jw-parent-walk-test.sh` (`assert_eq`, `PASS` and `FAIL` counters, a final `[[ "$FAIL" -eq 0 ]]`). The plugin root is `$SCRIPT_DIR/../..`. Assertions, one per guide file found in `references/issue-types/`:
  - `guides directory holds at least one guide`: the count of `*.md` files is not 0.
  - `<file> names its type in the H1`: the first line is `# <Name>`, and `<Name>` lowercased with spaces replaced by hyphens equals the file name without `.md`.
  - `<file> carries the nine headings in order`: the `## ` lines, joined with `|`, equal `Use when|Do not use when|Scale and duration|Owner|Required content|Parent and children|Ends when|Examples|Common mistakes`.
  - `<file> has text under every heading`: each section holds at least one non-blank line before the next `## `.

- [ ] **Step 3: Run the test and watch it fail.**
  Run: `bash plugins/jira-workflow/scripts/tests/issue-type-guides-test.sh`
  Expected: `FAIL: guides directory holds at least one guide`, exit 1.

- [ ] **Step 4: Write the four hierarchy guides:** `strategic-initiative.md`, `program.md`, `project.md`, `epic.md`.
  - The H1 is the type name. The nine headings follow the Global Constraints.
  - "Scale and duration" and "Ends when" restate the definitions table for that type. Add no numeric duration. The spec states none.
  - "Required content" lists the required sections for that type by their template headings (the Strategic Initiative one lists Purpose, KPIs, Out of scope, Decisions).
  - "Owner": a Strategic Initiative's owner is its assignee, and its go/no-go goes under Decisions. A Project's deliverable goes under Purpose or Deliverable, and its ship date goes in the Due date field. An Epic has one lead.
  - "Parent and children": a Strategic Initiative has no parent. A Program's parent is a Strategic Initiative. A Project's parent is a Program. An Epic's parent is a Project. Each holds the next type down.
  - "Do not use when": include "When the type is unclear, use the lower one."
  - The Strategic Initiative, Program, and Project guides open with one sentence: the type applies only where the site defines it.
  - Examples use invented names. Examples for a type never repeat the examples of another type.

- [ ] **Step 5: Run the test.** Expected: all PASS for the four files, exit 0.

- [ ] **Step 6: Write the eight remaining guides:** `story.md`, `bug.md`, `discovery.md`, `operations.md`, `support.md`, `incident.md`, `vulnerability.md`, `sub-task.md`.
  - Directly under the H1, put this line: `> **Draft.** Awaiting maintainer review.`
  - Draft from general practice. Pinned facts: Support and Incident are intake types by default and need no parent. Every other type needs a parent unless the team lists it in `hierarchy.intake_types`. Incident is a hard-signal type by default. A Sub-task's parent is a Story, and the guide says to use it sparingly. A Discovery ends when its findings comment is posted with a disposition on the first line.

- [ ] **Step 7: Run the test.** Expected: all PASS for twelve files.

- [ ] **Step 8: Verify.**
  - `~/.claude/skills/ste/scripts/ste-lint.pl --no-advisory plugins/jira-workflow/references/issue-types/*.md`: exit 0.
  - `grep -rniE 'level [0-9]|atlassian\.net' plugins/jira-workflow/references/issue-types`: no output.
  - `grep -rnE '\b[A-Z]{2,}-[0-9]+\b' plugins/jira-workflow/references/issue-types | grep -v 'PROJ-'`: no output.
  - A reviewer reads the twelve guides for organization-specific wording.

- [ ] **Step 9: Leave the guides and the test uncommitted.** Task 3 commits the stage. Run the test once more. Expected: all PASS.

---

### Task 2: Hierarchy reference and container templates

**Files:**
- Create: `plugins/jira-workflow/references/hierarchy.md`
- Modify: `plugins/jira-workflow/references/issue-templates.md` (add three sections after "Epic Format", before "Jira Formatting Rules")
- Modify: `plugins/jira-workflow/scripts/tests/issue-type-guides-test.sh`

**Interfaces:**
- Consumes: the twelve guide file names from Task 1.
- Produces: the template headings. Stage 2's script reads these headings, so they are a contract: Strategic Initiative uses `## Purpose`, `## KPIs`, `## Out of scope`, `## Decisions`. Program uses `## Purpose`, `## KPIs`, `## In scope`, `## Out of scope`, `## Decisions`. Project uses `## Purpose`, `## Deliverable`, `## In scope`, `## Out of scope`, `## Ends when`.

- [ ] **Step 1: Extend the test first.** Add assertions on `references/hierarchy.md`:
  - `hierarchy.md exists`.
  - `hierarchy.md links every guide`: for each file in `issue-types/`, the text `issue-types/<file>` appears in `hierarchy.md`.
  - `every guide link in hierarchy.md resolves`: each `issue-types/<name>.md` it mentions exists.

- [ ] **Step 2: Run the test.** Expected: `FAIL: hierarchy.md exists`.

- [ ] **Step 3: Write `hierarchy.md`.** Sections, in order:
  - Where levels come from: `hierarchyLevel` in the issue type metadata from `getJiraProjectIssueTypesMetadata`. A container is any issue whose type sits above the level that holds stories and bugs. Never hard-code a level number. The feature applies only where the site defines a type above Epic.
  - The definitions table, verbatim.
  - Which type is this: an ordered list of questions from the top down. Each question names one type and the test for it, drawn from the table. It ends with "When unclear, use the lower type."
  - What the alignment check reads: the heading-alias table and the required-section table, verbatim. State three rules: a label must own its whole line, an unknown heading is dropped, and an empty section counts as missing. Tell authors to record scope changes in the description, not only in a comment.
  - Owners and dates: the owner is the assignee. Dates go in the standard Due date field.
  - The guides: a bulleted list linking each of the twelve as `issue-types/<file>`. State what to read for a type with no guide, such as a renamed type. Use the guide of the nearest type by level. If none fits, use the decision list here.
  - Overriding a guide: `type_guide_dir` names a directory relative to the consuming repository's root. The shared file sets it, and the local file may override it. A file there with the same name replaces the shipped guide whole, and should keep the nine headings.

- [ ] **Step 4: Run the test.** Expected: all PASS.

- [ ] **Step 5: Add the three templates** to `issue-templates.md`, as sections named "Strategic Initiative Format", "Program Format", and "Project Format". Each is a fenced block that uses the exact headings from the Interfaces block, each with a bracketed placeholder line under it. Under the three, add one short paragraph with four rules. Put each label on its own line, because `Out of scope: text` on one line does not count. Record scope changes in the description. Set the Due date field. The owner is the assignee. Leave the Epic Format section unchanged.

- [ ] **Step 6: Verify.**
  - `ste-lint.pl --no-advisory` on both files: exit 0. `issue-templates.md` has no baseline violations.
  - `python3 ~/.claude/skills/lib/format-md-tables.py plugins/jira-workflow/references/hierarchy.md`, then confirm the diff holds only whitespace changes.
  - `grep -nE 'level [0-9]|atlassian\.net' plugins/jira-workflow/references/hierarchy.md plugins/jira-workflow/references/issue-templates.md`: no output.
  - `grep -nE '\b[A-Z]{2,}-[0-9]+\b' plugins/jira-workflow/references/hierarchy.md plugins/jira-workflow/references/issue-templates.md | grep -v 'PROJ-'`: no output.

- [ ] **Step 7: Leave the changes uncommitted.** Task 3 commits the stage. Run the test once more. Expected: all PASS.

---

### Task 3: Configuration docs, conventions, and README

**Files:**
- Modify: `plugins/jira-workflow/settings.example.md`
- Modify: `plugins/jira-workflow/references/conventions.md` (the "Issue Hierarchy" section)
- Modify: `plugins/jira-workflow/README.md` (the reference list)
- Modify: both version files

**Interfaces:**
- Consumes: `hierarchy.md` and the guide directory from Tasks 1 and 2.
- Produces: the documented key names, which Stage 2 and 3 must implement exactly: `hierarchy.anchor_type`, `hierarchy.required_sections`, `hierarchy.hard_signals.priorities`, `hierarchy.hard_signals.types`, `hierarchy.hard_signals.due_soon_days`, `hierarchy.hard_signals.blocks_phrases`, `hierarchy.priority_order`, `hierarchy.intake_types`, and `type_guide_dir`.

- [ ] **Step 1: Edit `settings.example.md`.**
  - Add two rows to the shared Options table. The first is `hierarchy` (No, `{}`, "Hierarchy alignment settings; see below"). The second is `type_guide_dir` (No, unset, "Directory of type guides that override the shipped ones").
  - Add a `### hierarchy` section after `### agile_stance`. It holds a table of the eight keys, with these defaults. Add a short JSON example that sets `anchor_type` and `intake_types`.
    - `anchor_type`: the highest level in the project's types.
    - `required_sections`: a map from type name to an array of section keys. The default is the required-section table above. Pin the shape with this JSON example and the four rules under it.
      ```json
      "required_sections": { "Program": ["purpose", "kpis", "in_scope"], "*": ["purpose", "ends_when"] }
      ```
      - Each array holds only `purpose`, `kpis`, `in_scope`, `out_of_scope`, `decisions`, and `ends_when`. An unknown key is a config error.
      - A listed type replaces its own default whole. Unlisted types keep their defaults.
      - The key `"*"` sets the rule for any container with no entry of its own. Its built-in default is `["purpose"]`.
      - An empty array requires nothing.
    - `hard_signals.priorities`: `["Highest", "High"]`.
    - `hard_signals.types`: `["Incident"]`.
    - `hard_signals.due_soon_days`: `7`.
    - `hard_signals.blocks_phrases`: `["blocks"]`.
    - `priority_order`: `["Highest","High","Medium","Low","Lowest"]`.
    - `intake_types`: `["Support", "Incident"]`.
  - State four facts in that section. The keys take effect with the `jira-align` skill, which a later release adds, and they do no harm before it. Only the shared file supplies them, and the local file ignores them. `anchor_type` is a type name that the script resolves to a level. A name that matches no type is an error.
  - In the Local Config options table, add a `type_guide_dir` row: a personal guide directory, where the local value wins as for other keys. Under the table, add one sentence: the local file ignores `hierarchy`.

- [ ] **Step 2: Edit the "Issue Hierarchy" section of `conventions.md`.** Keep the paragraph that says the project's own type set is authoritative. Replace the sketch tree with one that shows the container types above Epic as optional, and replace the last paragraph with a pointer to `references/hierarchy.md`. State that levels come from `hierarchyLevel`. Do not state a numeric level.

- [ ] **Step 3: Edit the README reference list.** Add bullets for `hierarchy.md` and `issue-types/`. Change the `issue-templates.md` bullet to mention the container templates.

- [ ] **Step 4: Verify.**
  - `ste-lint.pl --no-advisory` on the three files reports exactly the five baseline violations: `conventions.md` two, `settings.example.md` two, `README.md` one. The new text adds none.
  - `python3 ~/.claude/skills/lib/format-md-tables.py plugins/jira-workflow/settings.example.md`: the diff holds only whitespace changes in tables.
  - `grep -nE 'level [0-9]' plugins/jira-workflow/settings.example.md plugins/jira-workflow/references/conventions.md plugins/jira-workflow/README.md`: no output.
  - `git diff -U0 -- plugins/jira-workflow/settings.example.md plugins/jira-workflow/references/conventions.md plugins/jira-workflow/README.md | grep '^+' | grep -E '\b[A-Z]{2,}-[0-9]+\b' | grep -v 'PROJ-'`: no output. The pattern scans only added lines, because the three files already hold other example keys.
  - `bash ci/validate-plugins.sh`: pass.

- [ ] **Step 5: Bump the version and commit the stage.** Change `plugin.json` and the matching `marketplace.json` entry from 0.15.2 to 0.16.0. Run `bash ci/validate-plugins.sh`. Expected: pass. Stage every Stage 1 file by name, and commit once: `feat(jira-workflow): add issue type guides, container templates, and hierarchy settings docs (0.16.0)`.

---

## After this stage

- Stage 2 adds a test that ties the heading-alias table and the template headings to `jw-align.jq`. Stage 1 cannot test that, because the script does not exist yet.
- Stage 3 adds the `hierarchy` block to `jira-workflow.example.json`. Stage 1 leaves it out, because no code reads the keys yet.
- Stage 3 also removes the settings-doc sentence that says the `jira-align` skill arrives in a later release. That sentence goes stale when the skill ships.
- The maintainer reviews the eight draft guides and removes each draft line after review.
