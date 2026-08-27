---
status: accepted
---

# Split the Jira gate from the work engine

`jira-start` needed to continue past Jira bookkeeping into planning and
implementation. Rather than adding that as a seventh step to `jira-start`, the
work phase lives in a separate sibling skill, `jira-work`, which `jira-start`
hands off to only after its Definition-of-Ready check passes.

## Considered Options

- **One skill, Step 7 inline.** Rejected: a work phase inside `jira-start` is
  reachable past a failed DoR gate under a warn-only stance, and becomes the
  bypass that `jira-start`'s "Common Rationalizations" table exists to prevent.
  The gate has to be terminal, and a step that runs after it isn't.
- **Two skills (chosen).** The gate stays terminal because the engine is a
  different skill. It also makes the engine independently invocable, which is
  what resuming work in a fresh session requires, and matches tool surface to
  responsibility — the gate reads and reports, the engine edits code.

## Consequences

An independently invocable engine is itself a bypass risk: `jira-work` on a
never-started issue would plan and write code with no gate. So `jira-work`
redirects into `jira-start` when it finds no artifact, no matching branch, and
no trailered commits. One code path for starting work, reachable by either
command.
