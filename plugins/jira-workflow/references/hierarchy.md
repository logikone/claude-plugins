# Issue Hierarchy

A Jira site can define issue types above Epic. This reference says how the plugin reads that hierarchy, which type fits which work, and what a container's description must hold. Each type has its own guide.

## Where levels come from

The plugin reads each type's hierarchy level from `hierarchyLevel` in the issue type metadata that `getJiraProjectIssueTypesMetadata` returns on the V1 connector. The V2 connector lists no level in `listJiraProjectIssueTypesMetadata`, so the `issue_types` tool reads the level from an issue of the type. See `references/atlassian-connector.md`. A container is any issue whose type sits above the level that holds stories and bugs.

Never hard-code a level number, because sites differ. Hierarchy alignment applies only where the site defines a type above Epic. Where the site defines none, the plugin says so and stops.

## The definitions

| Type                 | Answers                                           | Ends when                                                        |
| -------------------- | ------------------------------------------------- | ---------------------------------------------------------------- |
| Strategic Initiative | Why we invest. Has an owner and a go/no-go.       | The team meets or drops the objective                            |
| Program              | Which long-running outcome, measured by KPIs      | The Program meets its KPI target, or the outcome stops mattering |
| Project              | One delivery milestone with a deliverable, a date | It ships                                                         |
| Epic                 | One capability, multi-sprint, one lead            | Its issues are done                                              |

These are the plugin's defaults. A repository can override the guides. See "Overriding a guide".

## Which type is this?

Ask these questions in order, and stop at the first yes.

1. Does the work say why we invest, with an owner and a go/no-go decision? Use a Strategic Initiative.
2. Is the work a long-running outcome that KPIs measure, with no single ship date? Use a Program.
3. Is the work one delivery milestone, with a deliverable and a date? Use a Project.
4. Is the work one capability that takes several sprints and has one lead? Use an Epic.
5. Is the work one unit that an Epic holds? Pick the closest guide below: a Story, Bug, Discovery, Operations, Support, Incident, Vulnerability, or Sub-task.

When unclear, use the lower type.

## What the alignment check reads

The check reads each container's description. It matches section labels by name, so an existing issue counts without a rewrite when its headings match.

| Key              | Accepted headings                                         |
| ---------------- | --------------------------------------------------------- |
| `purpose`        | Purpose, Objective, Motivation, Problem, Why, Deliverable |
| `kpis`           | KPIs, Success Metrics, Key Outcomes, Outcomes             |
| `in_scope`       | Scope, In scope                                           |
| `out_of_scope`   | Out of scope, Not in scope, Not doing, Non-goals          |
| `decisions`      | Decisions, Key Decisions                                  |
| `ends_when`      | Ends when, Done when, Definition of Done, Exit criteria   |
| `admission_test` | Admission test, Admission rule                            |

A container needs these sections by default:

| Level                | Required sections                                |
| -------------------- | ------------------------------------------------ |
| Strategic Initiative | purpose, kpis, out_of_scope, decisions           |
| Program              | purpose, kpis, in_scope, out_of_scope, decisions |
| Project              | purpose, in_scope, out_of_scope, ends_when       |
| Epic                 | purpose                                          |
| Any other container  | purpose                                          |

Three rules apply to every label:

- A heading, a bold line, or a plain line counts as a label only when it owns its whole line. `Out of scope: text` on one line does not count.
- The check drops a heading that the table does not list.
- A section with no text counts as missing.

Record scope changes in the description, not only in a comment. The check does not read comments.

A team can change the required sections with `hierarchy.required_sections`. See `settings.example.md`.

## What the review reads

`jw-review.sh` reads the same section headings as the alignment check, so a container that
passes one passes the other. It adds three more inputs:

- The label `catch-all` marks a container as a catch-all. A catch-all is an allowed exception. It
  needs the sections in `hierarchy.review.catch_all_sections`, which are `purpose` and
  `admission_test` by default, and it skips the rules for delivery containers.
- A label `review-ok-<code>` on an issue dismisses one finding on that issue. The code is the
  finding code, such as `review-ok-ready-to-close`.
- The settings under `hierarchy.review` set the limits for age, size, and staleness. See
  `settings.example.md`.

## Owners and dates

The owner is the assignee. Dates go in the standard Due date field, and the alignment check reads that field on containers.

## The guides

Containers:

- [Strategic Initiative](issue-types/strategic-initiative.md)
- [Program](issue-types/program.md)
- [Project](issue-types/project.md)
- [Epic](issue-types/epic.md)

Work items:

- [Story](issue-types/story.md)
- [Bug](issue-types/bug.md)
- [Discovery](issue-types/discovery.md)
- [Operations](issue-types/operations.md)
- [Support](issue-types/support.md)
- [Incident](issue-types/incident.md)
- [Vulnerability](issue-types/vulnerability.md)
- [Sub-task](issue-types/sub-task.md)

A site can rename a type, so a type can have no guide of its own. Read the guide of the shipped type that sits at the same place in the hierarchy. If none fits, use the questions above.

## Overriding a guide

`type_guide_dir` names a directory, relative to the consuming repository's root. The shared file sets it, and the local file may override it. A file in that directory with the same name as a shipped guide replaces that guide whole. Keep the nine headings in the replacement.
