# claude-plugins

A personal Claude Code plugin marketplace. The vocabulary below is the language
used when designing and reviewing plugins in this repo. Terms are grouped by the
plugin that owns them: `jira-workflow`, whose skills mediate between a Jira board
and a working repo, and `deep`, whose skills research a subject and turn the
result into a plugin component.

## Language — jira-workflow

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
the DoR check (`jw-dor.sh`).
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

### Hierarchy

**Container**:
An issue of a type that can hold other issues: an Epic, or any type above it.
_Avoid_: parent issue, epic-tier

**Chain**:
The path of parent links from an issue up to the last parent it has.
_Avoid_: ancestry, hierarchy path

**Chain top**:
The highest issue in a chain. An issue with no parent has no chain top.
_Avoid_: anchor ancestor, root, anchor

**Anchor level**:
The hierarchy level at which a chain counts as complete. A chain whose top sits
below it is incomplete.
_Avoid_: top level, goal level

**Conflict**:
A judgment that one quoted out-of-scope line of a container plainly covers an
issue.
_Avoid_: violation, out-of-scope hit

**Weak fit**:
A judgment that an issue's summary does not match the purpose or scope of its
container. It asks for a look and never changes the issue's rank.
_Avoid_: drift, mismatch, creep

### Mod

**Configured repo**:
A repo that has opted in to jira-workflow by holding the shared config file at
its root. The mod acts only in a configured repo.
_Avoid_: jira repo, enabled repo, initialized repo

**Guard**:
The mod's refusal of a Jira create call whose issue type the project does not
have. It never refuses for any other reason, and it passes the call when it
cannot check.
_Avoid_: validator, blocker, type check

**Mirror**:
A person's copy of the issues of one Jira project, kept on that person's machine
outside any repo. It is derived data, and Jira stays the record. The mod ranks the
mirror by text similarity, and a ranking never decides.
_Avoid_: index, local copy, backup, cache

## Language — deep

**Run**:
One `deep-workflow` invocation's whole effort — classification, plan, research,
and generation — identified by a slug and recorded in a manifest.
_Avoid_: session, workflow, job

**Manifest**:
The on-disk record of a run: its goal, its resolved settings, and its list of
research artifacts with per-artifact status.
_Avoid_: state file, run file, plan

**Research artifact**:
A profile JSON or report JSON that a research skill writes. Always qualified in
prose — bare "artifact" belongs to `jira-workflow`. Two places are exempt and
stay short: prompt copy a user reads mid-run ("Progress: 3/4 artifacts"), where
there is no `jira-workflow` in sight to confuse it with, and the identifiers
`artifacts[]` and `ARTIFACT:`. The rename is finished; do not extend it there.
_Avoid_: artifact (unqualified, in prose), output, result

**Component**:
The thing a run exists to produce — an agent definition, a skill, or a
reference document — written from the run's research.
_Avoid_: output, artifact, deliverable, scaffold

**Destination**:
Where a generated component lands — a marketplace plugin, the repo's `.claude/`,
the user's `~/.claude/`, or a named directory. A kind plus, for some kinds, a
name.
_Avoid_: target plugin, output location, install path

**Primary source**:
The one research artifact in a run that drives a generated component's name,
description, and template choice.
_Avoid_: main artifact, root artifact

**Supporting source**:
Any other `done` research artifact in the run, rendered into the generated
component's Supporting Knowledge section.
_Avoid_: secondary artifact, extra research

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
- A **chain** runs from an issue to its **chain top**; the chain counts as
  complete only when the **chain top** sits at or above the **anchor level**.
- Only a **container** can be a **chain top**.
- The **guard** acts only in a **configured repo**. Elsewhere it passes every
  create call.
- A **mirror** belongs to a person and a Jira project, never to a repo. A
  **configured repo** reads the mirrors of its `jira_projects`.
- A **run** has exactly one **manifest**, and the **manifest** is the authority
  on the run — not the conversation that produced it.
- A **run** has one **primary source** and zero or more **supporting sources**,
  both drawn from its `done` **research artifacts**.
- A **research artifact** outlives the **run** that produced it, and can be used
  by a later run or by a directly invoked skill.
- A **run** records one **destination**, and a **destination** plus a **component**
  type resolves to exactly one path.
- A **run** produces at most one **component**, recorded on the **manifest** once
  it exists.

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
- "artifact" meant two unrelated things: a depth election's durable record in
  `jira-workflow`, and a research output in `deep` (a meaning baked into
  `deep-artifact.sh`). Resolved: bare **artifact** stays `jira-workflow`'s;
  `deep`'s is always **research artifact**. Qualify outside a plugin-scoped
  discussion.
- "guard" and "gate" both mean a check that can refuse. Resolved: a **gate
  skill** permits or refuses the next step of a piece of work. The **guard** is a
  mod hook that refuses one kind of Jira create call. They never share a name.
- "handoff" was used both for the in-session gate→engine continuation and for
  standalone re-invocation of the engine. Resolved: **handoff** is any in-session
  continuation between the two, in either direction; standalone invocation is the
  *fallback* path and pays a re-read.
