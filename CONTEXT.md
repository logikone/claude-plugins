# claude-plugins

A personal Claude Code plugin marketplace. The vocabulary below is the language
used when designing and reviewing plugins in this repo — chiefly `jira-workflow`,
whose skills mediate between a Jira board and a working repo.

## Language

### Skill kinds

**Gate skill**:
A skill whose job is to permit or refuse the next step, and which stops either
way.
_Avoid_: check skill, validator

**Engine skill**:
A skill that changes code or state after a gate has permitted it.
_Avoid_: worker skill, executor

**Handoff**:
The in-session continuation between a gate skill and an engine skill, in either
direction, carrying already-read context rather than a formal parameter.
_Avoid_: chaining, passing control, delegation

### Work shaping

**Depth election**:
The user's explicit choice of how much planning a piece of work gets, made once
per issue after seeing the read of that issue.
_Avoid_: depth decision, planning mode, complexity level

**Election row**:
One offered value of a depth election — Spike, Bounded, Architectural, Just do
it, or Stop here.
_Avoid_: option, path, tier

**Artifact**:
A durable record a depth election produces: a spec file, a plan comment, or a
findings comment. Some elections produce none.
_Avoid_: output, deliverable, document

**Ratchet**:
The rule that a depth election may be raised mid-work but never lowered, and
only by asking.
_Avoid_: escalation, upgrade

### Jira quality

**Agile stance**:
The project-wide setting deciding whether a quality gap blocks, warns, or is
only format-checked — `textbook`, `pragmatic`, or `structural`.
_Avoid_: strictness, enforcement level, mode

**Gap**:
One failed or warned Definition-of-Ready criterion for an issue, as reported by
`jira-quality-checker`.
_Avoid_: issue, violation, finding

**Inherited gap**:
A gap the quality checker reported and the user knowingly left unresolved when a
warn-only stance let the gate pass.
_Avoid_: open gap, ignored gap

**Discovered gap**:
A defect in an issue that only reading the code reveals, so the quality checker
could never report it.
_Avoid_: code gap, new gap

**Disposition**:
The stated outcome of a spike — feasible, not feasible, already solved — carried
as the first line of its findings comment.
_Avoid_: result, conclusion, verdict

**Write-back**:
A change `jira-work` makes to the Jira issue as a result of what planning
revealed, always drafted and confirmed before sending.
_Avoid_: sync, update, push

## Relationships

- A **gate skill** performs a **handoff** to an **engine skill** only when its
  gate passes; a failed gate is terminal.
- An **engine skill** performs the reverse **handoff** — into the gate skill —
  when asked to continue work that was never started.
- A **depth election** has exactly one chosen **election row** per issue and
  produces zero or one **artifact**.
- The **ratchet** governs re-running a **depth election**, never bypassing it.
- An **agile stance** decides whether a **gap** blocks a gate or merely warns.
- A **discovered gap** triggers a **write-back**; an **inherited gap** does not —
  it only floors the **depth election**'s recommendation.
- **Stop here** is an **election row**, not an absence of election — the
  election is always asked.

## Example dialogue

> **Dev:** "If the DoR check warns rather than fails, does `jira-start` still
> hand off?"
> **Domain expert:** "Yes — under `pragmatic` a **gap** warns, the gate passes,
> and the **handoff** happens. Under `textbook` the same gap fails, and the gate
> is terminal: no **depth election**, no code."
>
> **Dev:** "And if the user wants only the Jira bookkeeping?"
> **Domain expert:** "That's **Stop here** — an **election row**. The
> **depth election** is still asked; they just elect no work."

## Flagged ambiguities

- "plans" meant two different directories: `plugins/jira-workflow/plans/` (the
  plugin's own layer plans) and plan files written inside a consuming repo.
  Resolved: always qualify which.
- "gap" covered both criteria the checker can see and defects only the code
  reveals. Resolved: **inherited gap** vs. **discovered gap** — they have
  different consequences.
- "handoff" was used both for the in-session gate→engine continuation and for
  standalone re-invocation of the engine. Resolved: **handoff** is any in-session
  continuation between the two, in either direction; standalone invocation is the
  *fallback* path and pays a re-read.
