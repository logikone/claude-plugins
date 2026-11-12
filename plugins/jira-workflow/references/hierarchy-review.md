# Hierarchy review reference

The `jira-hierarchy-review` skill loads this file. It holds what the skill needs for
judgment: how to read the digest, what a proposal looks like, and the rules that the
review keeps. The scripts hold every rule that a script can follow. This file holds
the rest.

## Reading the digest

`jw-review.sh digest` prints plain text. A line holds fields that a tab separates.
Read the whole digest. It has no limit, and it holds every item that needs judgment.
The first line starts with `#` and gives the date, the counts, and the queries that the
server counts verified. A query that is not verified has no `--expect` count behind it.

| Section              | What a line holds                                                                        |
| -------------------- | ---------------------------------------------------------------------------------------- |
| `== act`             | A finding that probably needs a change: code, key, type, status, summary.                |
| `== notice`          | A finding to weigh, in the same fields. It leaves out `no-parent`.                       |
| `== orphans`         | An open issue with no parent: group, key, type, labels, summary. Each sits in one group. |
| `== no-parent`       | A container below the anchor level with no parent, in the fields of a finding.           |
| `== catch-all-hints` | A marked catch-all, or an unmarked container whose title suggests one.                   |
| `== candidate-text`  | The whole description of each `ready-to-close` candidate and each catch-all.             |
| `== containers`      | Every open container: key, type, status, open child count, parent, updated, summary.     |

A group name starts with `label:` or `word:`, or it is `ungrouped`. A group is a hint that
issues belong together. It is not a verdict. `== containers` is the list of parents that a
proposal can name.

## Findings and what they mean

- `ready-to-close`: an open container with children, and every child closed.
- `empty-container`: an open container with no child, in progress or older than the grace period.
- `open-under-closed`: an open issue under a closed container.
- `missing-section`: a container lacks a section that its rule requires.
- `no-parent`, `stale`, `long-running`, `too-large`, `catch-all-large`: notices.

A marked catch-all (the label `catch-all`) is an allowed exception with its own rule. Never
propose to close one only because it has no end.

## Proposals

Write the proposals as one JSON array. Each proposal is an object:

- `kind`: what the proposal is mostly about.
- `title`: a short name. The messages of `plan` use it.
- `rationale`: one or two sentences, in plain words.
- `evidence`: the keys from the digest that led to the proposal. At least one.
- `covers`: the finding codes that the proposal answers. Give it when an evidence key has more than
  one `act` finding, and `plan` refuses the proposal without it. Without `covers`, a proposal answers
  every `act` finding on its evidence keys.
- `actions`: a list of actions. It can be empty only for kind `none`.

A kind `none` proposal is the explicit "no action" line. Use it for an `act` finding that the owner
keeps on purpose. It takes no actions, and its `rationale` gives the reason. It sorts last.

Kinds: close, move, create, edit, label, none.

Each action names itself in `action`. The vocabulary is closed:

Actions: move, create-container, edit-description, transition, label.

| Action             | Fields                                                                                   |
| ------------------ | ---------------------------------------------------------------------------------------- |
| `move`             | `issue`, `from` (a key or null), `to` (a container exactly one level above `issue`).     |
| `create-container` | `ref`, `type`, `summary`, `parent`, `description` (markdown), `adopt` (keys to move in). |
| `edit-description` | `issue`, `text` (the whole new description, in markdown), `expect_updated`.              |
| `transition`       | `issue`, `to`, and `resolution` as an optional hint.                                     |
| `label`            | `issue`, `add` (a list), `remove` (a list).                                              |

Transitions: Done, Declined, Backlog.

- `ref` is a name that is local to the plan, such as `new-1`. A later action names the new
  container as `@new-1`. Put a `create-container` and the moves into it in one proposal, or in a
  proposal that sorts before the proposals that use the ref.
- `expect_updated` is the `updated` value that the digest saw. Copy it from the container row of
  the digest, where it sits before the summary. `plan` checks it against the report. A later apply
  step stops when the issue changed since. The digest shows `updated` for containers only, so edit
  the description of a container, and not of another issue.
- A `move` never has a null `to` in this version.
- A container closes only after every open child moved or closed first, in the same proposal.

`plan` sorts the proposals by kind, first evidence key, and title. It then gives them the ids
`P1` to `Pn`. Never write an id.

## Rules of judgment

1. Never judge priority. The review finds structure, and it never ranks work.
2. Read a container's own text before you propose a close. Find it under `== candidate-text`.
   Never infer a definition of done from the children.
3. Give each `act` finding a proposal or a one-line reason. Write the reason as a kind `none`
   proposal. A reason such as "the owner keeps this epic open on purpose" is enough. An `act`
   finding that has neither shows up in `uncovered_act`, and the owner sees it.
4. Never invent a definition of done. For a `missing-section` finding, draft the section from
   the container's own text and its children, and mark the draft as a draft in the rationale.
5. Cite only keys that the digest shows. `plan` refuses a key that the report lacks.
6. Group orphans into a new container only when three or more share a theme, and give the new
   container an end condition in its `description`.
7. A judgment is advice. It is not stored, and no later run reads it.

## Overlap hints

After the report, the skill calls `superseded_scan` for the project. The tool lists pairs of an
old open issue and a newer issue that shares its text. It ranks the local mirror by
text similarity, and it is not a judgment. Print each pair as the tool prints it, and add no verdict.
A person decides whether the newer issue covers the old one.

A pair is a hint and not a finding. It has no code, it needs no proposal, and `plan` never reads
it. The hints never enter `plan.json` or `plan.md`. A finding promises the same bytes for every
teammate, and a mirror depends on the time of its last sync.

## The plan file

The skill saves the plan as `plan.md` and `plan.json`. The plan goes in the path that the user names,
else in the temporary directory, and never in a repository. It holds issue keys and text from an
internal Jira site. Print the path.

`plan.json` has `plan_version`, `vocab`, `project`, `today`, `counts`, `findings`, `proposals`,
and `uncovered_act`. `plan.md` shows the same content as a document.

## What `plan` refuses

`plan` exits 2 and names the proposal for each of these:

- a key that the report does not hold, in `evidence` or in an action;
- an action outside the vocabulary;
- a `move` to a container at the wrong level, or with no target;
- a `create-container` whose parent is not exactly one level above its type;
- a `@ref` that no earlier action creates;
- a close of a container that still has an open child, unless the same proposal moves or closes
  that child first.

Fix the named proposal and run `plan` again.
