---
status: accepted
---

# jira-work owns classification; dispatched skills execute

`jira-work` asks the user to elect planning depth (Spike / Bounded /
Architectural / Just do it / Stop here), then performs that election's
design-and-approval step itself before dispatching to `superpowers` skills for
execution. It does not route through `superpowers:brainstorming`, even though
the election vocabulary is deliberately borrowed from it.

## Considered Options

- **Dispatch to `brainstorming` and let it classify.** Rejected:
  `brainstorming` classifies on arrival and announces the classification, so
  entering it after an election asks the user the same question twice and lets
  the two answers disagree — with its one-way ratchet locking in whichever it
  picked.
- **Dispatch to `brainstorming`, passing the election in as the
  classification.** Rejected: a prompt is a request, not a contract. Nothing
  obliges a cross-plugin skill to defer to an argument the plugin API cannot
  enforce. The same reasoning applies to commit trailers and artifact
  filenames, which `jira-work` therefore also writes itself.
- **`jira-work` owns classification (chosen).** The election is made by the
  skill that read the ticket. Dispatch is reserved for what those skills are
  genuinely better at: red/green discipline, phase-by-phase plan execution.

## Consequences

`jira-work` and `brainstorming` describe overlapping process in their own
words, so improvements to `brainstorming`'s design guidance are not inherited.
This duplication is deliberate — a future reader seeing it should not "fix" it
by routing through `brainstorming`.
