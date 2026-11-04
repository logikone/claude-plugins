---
status: proposed
---

# Alignment judgment is advisory and unstored

Hierarchy alignment has two layers. A tested script, `jw-align.sh`, computes
everything a rule can decide: the chain, the verdict, the flags, the hard
signals, and the order. The `jira-align` skill adds model judgment on top: a
suggested parent for an orphan, `conflict`, and `weak fit`. Judgment is advisory.
It never changes a verdict or the order, and the plugin never stores it. When a
person accepts or dismisses a judgment, the answer goes into Jira as a parent
link or a `fit-ok-<parent key>` label. Jira then carries the shared answer for
every teammate.

## Considered Options

- **Put judgment in the script.** Rejected: a script cannot read prose, and the
  prose in ancestor descriptions is the signal that matters.
- **Cache judgments per user.** Rejected: model output varies from run to run.
  Two teammates would hold different cached answers for the same issue. The team
  standard is the same answer for everyone.
- **Cache judgments in a shared file in the repository.** Rejected: the file goes
  stale when a description changes. It also adds merge conflicts and a second
  source of truth beside Jira.
- **Advisory and unstored, with Jira as the record (chosen).** Every run pays for
  model calls. The cost shrinks over time: each accepted suggestion becomes a
  parent link, and each dismissal becomes a label. Neither is judged again.

## Consequences

The report labels every judgment "model judgment, may differ per run". The
mechanical report is the shared answer.

A false `weak fit` returns on every run until someone dismisses it with the
label. A re-parent voids the label on purpose.

A future reader may want a judgment cache to save calls. Do not add one. If cost
becomes a problem, narrow what the skill judges before storing any model output.
Judge containers, not issues.
