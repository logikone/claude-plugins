# claude-plugins

A personal plugin marketplace for Claude Code. It also ships `jira-workflow` for Codex. The vocabulary
below is the language that this repo uses to design and review plugins. Terms sit under the plugin that
owns them. `jira-workflow` has skills that connect a Jira board to a working repo. `deep` has skills that
research a subject and turn the result into a plugin component. The `sentinel`, `docs-audit`, and
`codex-watch` plugins have a short section each.

## Language — jira-workflow

### Skill kinds

**Gate skill**:
A skill that permits or refuses the next step. A refusal is terminal. A pass on a leaf issue hands off to the
engine skill. On a container, the gate follows container triage.
_Avoid_: check skill, validator

**Engine skill**:
A skill that plans and changes code or state after a gate permitted it. `jira-work` is the engine skill.
_Avoid_: worker skill, executor

**Handoff**:
The in-session continuation between a gate skill and an engine skill. It carries already-read context, such
as the quality report, the issue brief, and its `Raw:` path. It does not use a formal parameter.
_Avoid_: chaining, passing control, delegation

### Work shaping

**Depth election**:
The user's explicit choice of how much planning a piece of work gets. The user makes it after seeing the
read of the issue. A ratchet or a resume can prompt another election. An existing plan skips it.
_Avoid_: depth decision, planning mode, complexity level

**Election row**:
One offered value of a depth election: Spike, Bounded, Architectural, Just do it, or Stop here. Each
election chooses one row.
_Avoid_: option, path, tier

**Artifact**:
A durable record that a depth election produces. It is a spec file, a plan file, a plan comment, or a
findings comment. Architectural work can produce a spec file and a plan comment. Some elections produce none.
_Avoid_: output, deliverable, document

**Ratchet**:
The rule that a depth election can rise during the work but never fall, and only by asking.
_Avoid_: escalation, upgrade

**Merge chain**:
The saved record of the last completed step of one issue, from kickoff through closure. `jira-start
--through merge` writes it with `jw-chain.sh`. It needs separate approval of the spec and of the merge.
Do not confuse it with a chain of parent links.
_Avoid_: pipeline, run

### Jira quality

**Agile stance**:
The setting that decides whether a quality gap blocks, warns, or gets only a format check: `textbook`,
`pragmatic`, or `structural`. Each Jira project can set its own stance, and each gate applies the stance
of the issue's project.
_Avoid_: strictness, enforcement level, mode

**Definition of Ready**:
The conditions that must hold before work starts. `jw-dor.sh` checks the five criteria that a script can
check. The sixth criterion, dependencies, is a manual check.
_Avoid_: DoR checklist, readiness gate

**Definition of Done**:
The conditions that must hold before an issue closes. `jira-done` checks them. `textbook` blocks a start
on a readiness gap. The user can override a completion gap on the issue that they close directly. The
parent walk keeps its mandatory stops.
_Avoid_: closure checklist

**Gap**:
One unmet criterion for an issue. Qualify it as a readiness gap (from `jw-dor.sh`), a completion gap (from
`jira-done`), or an INVEST gap (from `jira-groom`).
_Avoid_: issue, violation, finding

**Second opinion**:
A review of the issue text when a label check finds a gap in a nonempty description. The reviewer accepts
the criterion only when the text states explicit, testable conditions.
_Avoid_: override, waiver

**Inherited gap**:
A gap that the quality checker reported and the user knowingly left open when a warn-only stance let the
gate pass. It comes from kickoff.
_Avoid_: open gap, ignored gap

**Discovered gap**:
A defect in an issue that only the code shows, such as a failed acceptance criterion. Planning can also
find again an inherited gap and add evidence from the code.
_Avoid_: code gap, new gap

**Disposition**:
The stated outcome of a spike: feasible, not feasible, or already solved. It is the first line of the
findings comment.
_Avoid_: result, conclusion, verdict

**Write-back**:
A change that `jira-work` makes to the Jira issue because of what planning showed. The skill drafts it and
the user confirms it before it goes out.
_Avoid_: sync, update, push

**Issue brief**:
A summary of one issue that the `issue_brief` tool returns. Its last `Raw:` line gives the path of the
complete saved Jira reply, so a script can read that reply without a second fetch.
_Avoid_: spool, dump, issue cache

**Field role registry**:
The cache of which Jira field plays which role (`points`, `sprint`, or `epic_link`) for a project and an
issue type. A project-wide entry uses the type `*`. A recorded absence counts as a cache hit.
_Avoid_: field table, field cache

### Hierarchy

**Container**:
An issue of a type that can hold other issues: an Epic, or any type above it.
_Avoid_: parent issue, epic-tier

**Container triage**:
The kickoff path for a container. `jira-start` ranks the container's child issues, checks the top
candidates, and offers a leaf to start or a transition for the container. It stops without a ranking when
the fetch exceeds four child levels or 500 descendants.
_Avoid_: epic planning, backlog sort

**Chain**:
The parent links of an issue, nearest parent first. The alignment walk ends at an issue with no parent, at
the first parent in another project, or at a parent that no input holds. `chain_context` follows parents
across projects until the chain ends, loops, reaches six ancestors, or a read fails.
_Avoid_: ancestry, hierarchy path

**Chain top**:
The last issue in a chain. An issue with no parent has no chain top. A Story can be the chain top of a
Sub-task.
_Avoid_: anchor ancestor, root, anchor

**Anchor level**:
The hierarchy level at which a chain counts as complete. `hierarchy.anchor_type` sets it, and the highest
listed level is the default. A chain whose top sits below it is incomplete.
_Avoid_: top level, goal level

**Verdict**:
The class that `jw-align.sh` gives an issue, such as `aligned` or `stale`. A flag adds context to a
verdict. The script owns both, and a judgment never changes them.
_Avoid_: result, status

**Judgment**:
The advice that the `jira-align` skill adds to a verdict: `conflict`, `weak fit`, or `can't tell`. It is
advisory and stays unstored. The model advises on fit. A person decides whether issues duplicate or
supersede each other.
_Avoid_: decision, ruling

**Conflict**:
A judgment that one quoted out-of-scope line of a container plainly covers an issue.
_Avoid_: violation, out-of-scope hit

**Weak fit**:
A judgment that the summary of an issue does not match the purpose or scope of its container. It needs a
quoted line and the container key. It asks for a look and never changes the rank. `fit-ok-<parent key>`
dismisses it for that parent.
_Avoid_: drift, mismatch, creep

**Catch-all**:
A container that holds work with no better home. The label `catch-all` marks it. The label name comes from
`hierarchy.review.catch_all_label`. A catch-all needs the sections that `hierarchy.review.catch_all_sections` lists. By default these are a
purpose and a rule for admitting work. The label
`review-ok-<code>` dismisses one finding on one issue.
_Avoid_: backlog bucket, misc epic

### Mod

**Configured repo**:
A repo that has opted in to jira-workflow with the shared config file at its root. `jw-config.sh root`
finds that root. A linked worktree uses its own shared config, and falls back to the copy in the main
checkout. The mod acts only in a configured
repo.
_Avoid_: jira repo, enabled repo, initialized repo

**Mod tool**:
One of the seven data tools of the mod: `issue_types`, `review_fetch`, `similar_issues`,
`parent_candidates`, `chain_context`, `superseded_scan`, and `issue_brief`. Claude Code registers them in
every session. A call needs the shared config. Codex serves the same seven through MCP.
_Avoid_: hook, helper

**Guard**:
The mod's refusal of a Jira create call. Name the host. On Claude Code, the guard refuses only a type that
the project lacks, and it passes the call when it cannot check. On Codex, the guard also denies a create
that has no matching type-cache hit or preflight decision from `issue_types`.
_Avoid_: validator, blocker, type check

**Read warning**:
The hint on a wide `getJiraIssue` call, which uses `view: full`, `view: evidence`, or `fields: ["*all"]`, on
Claude Code and on Codex. It points the caller to `issue_brief`. It never refuses a call, and it
passes the call when it cannot run. Some skills make wide reads on purpose, so the warning does not mean the call is wrong.
_Avoid_: read guard, deny, block

**Host**:
The client that runs a skill and supplies the authenticated Jira connector: Claude Code or Codex. A host
read returns the Jira data that a workflow tool requests.
_Avoid_: client, runtime, platform

**Codex offload**:
The route that sends eligible Jira text to the Codex companion for analysis. Grooming and hierarchy review
use it. The calling skill validates the reply and runs the analysis locally when the route fails or the
project opts out.
_Avoid_: delegation, handoff

**Mirror**:
A person's copy of the issues of one Jira project, kept in the config directory of the host. It sits
outside every consuming repo, and worktrees share it. It is derived data, and Jira stays the record. The
similarity tools rank the mirror by text, and `chain_context` follows parent links. A ranking never
decides. A failed refresh falls back to the last readable mirror, and the answer shows its age.
_Avoid_: index, local copy, backup, cache

## Language — deep

**Run**:
The whole effort of one research task in `deep-workflow`: classification, plan, research, and optional
generation. A slug identifies it and a manifest records it. A stopped run resumes by slug, and it can
finish with no component.
_Avoid_: session, workflow, job

**Manifest**:
The on-disk record of a run: its goal, its resolved settings, and its list of research artifacts with the
status of each.
_Avoid_: state file, run file, plan

**Research depth**:
The amount of research that a run does: `standard` or `comprehensive`. A run keeps its depth when it
resumes. Do not confuse it with a depth election in `jira-workflow`.
_Avoid_: level, thoroughness

**Research artifact**:
A profile JSON or a report JSON that a research skill writes. A profession gets a profile. A topic gets a
report. Markdown companions present the research to readers. Always qualify the term in prose, because a
bare "artifact" belongs to `jira-workflow`. Two places stay short: prompt copy that a user reads during a
run, and the identifiers `artifacts[]` and `ARTIFACT:`. The instructions of the `deep` skills also use the
bare word. Do not extend the rename to those places.
_Avoid_: artifact (unqualified, in prose), output, result

**Component**:
The thing that a run exists to produce: an agent definition, a skill, or a reference document. The skill
writes it from the research of the run.
_Avoid_: output, artifact, deliverable, scaffold

**Destination**:
Where a generated component lands: a marketplace plugin, the `.claude/` of the repo, the `~/.claude/` of
the user, or a named directory. A kind, plus a name for some kinds. The user can also choose display only
(`none`) or defer the choice to generation.
_Avoid_: target plugin, output location, install path

**Primary source**:
The research artifact that drives the name, description, and template of a generated component. Generation
picks the `done` entry whose note is `primary`, or the first `done` entry when none has the note.
_Avoid_: main artifact, root artifact

**Supporting source**:
Any other `done` research artifact in the run. The skill renders it into the Supporting Knowledge section
of the component.
_Avoid_: secondary artifact, extra research

## Language — other plugins

**Sentinel**:
A named Claude Code session that accepts hand-offs from other sessions. Its scope says what to send. A
heartbeat updates its `last_seen` time. `registry.sh` owns the registry under `~/.claude/sentinels/`.
_Avoid_: watcher, router

**Finding** (`docs-audit`):
One docs defect that a detector records. Its fix class is `auto` or `flag-only`. A path on the operational
denylist is always `flag-only`.
_Avoid_: issue, violation

**Convergence** (`docs-audit`):
The end of an audit run: two consecutive iterations with zero findings and zero fixes. The iteration limit
otherwise ends the run with `TIMEOUT`.
_Avoid_: completion, done

**Job monitor** (`codex-watch`):
The monitor that polls the Codex companion and reports job events in the session. A job is stalled after
ten minutes without an update. The watcher is degraded after five consecutive poll failures.
_Avoid_: watcher, poller

## Relationships

- A **gate skill** performs a **handoff** to an **engine skill** only when its gate passes. A failed gate
  is terminal.
- An **engine skill** performs the reverse **handoff** into the gate skill when the user asks it to
  continue work that never started.
- A **depth election** chooses one **election row** each time the user makes it. The election produces zero
  or more **artifacts**.
- The **ratchet** governs a rerun of a **depth election**. It never bypasses the election.
- An **agile stance** decides whether a **gap** blocks a gate or only warns.
- A **discovered gap** can trigger a **write-back**. An **inherited gap** does not. An unresolved
  acceptance-criteria failure sets the floor of the **depth election** recommendation at Bounded.
- **Stop here** is an **election row**, not the absence of an election. A fresh leaf kickoff always offers
  it. A container stops after its **container triage**.
- A **chain** runs from an issue to its **chain top**. The chain counts as complete only when the **chain
  top** sits at or above the **anchor level**.
- A **container** is the usual **chain top**. A Story can be the **chain top** of a Sub-task.
- A **verdict** comes from the script. A **judgment** advises on it and never changes it.
- The **guard** acts only in a **configured repo**. Elsewhere it passes every create call.
- The **read warning** acts only in a **configured repo**. It never replaces the **guard**, and it never refuses a call.
- A **mirror** belongs to a person and a Jira project, never to a repo. A **configured repo** reads the
  mirrors of its `jira_projects`.
- A **run** has exactly one **manifest**. The **manifest** is the authority on the run, not the
  conversation that produced it.
- A **run** with generation has one **primary source** and zero or more **supporting sources**. Both come
  from its `done` **research artifacts**.
- A **research artifact** outlives the **run** that produced it. A later run or a directly invoked skill
  can use it.
- A **run** records one **destination**, or `null` when the user defers the choice. For a file destination,
  the **destination**, the **component** type, and the slug propose one path. The user confirms it before
  the skill writes. Display only has no path.
- A **run** produces at most one **component**. The **manifest** records it once it exists.

## Example dialogue

> **Dev:** "If the DoR check warns rather than fails, does `jira-start` still hand off?"
> **Domain expert:** "Under `pragmatic`, yes. The report still says WARN, the user confirms, the gate
> passes, and the **handoff** happens. Under `textbook`, any open **gap** blocks the gate, even a warning.
> The gate is terminal: no **depth election**, no code."
>
> **Dev:** "And if the user wants only the Jira bookkeeping?"
> **Domain expert:** "That is **Stop here**, an **election row**. The **depth election** is still asked.
> The user elects no work."

## Flagged ambiguities

- "plans" meant two different directories: `dev/jira-workflow/plans/` (the layer plans of the plugin) and
  `docs/superpowers/plans/` (the implementation plans that `jira-work` writes in a consuming repo).
  Resolved: always qualify which.
- "gap" covered both the criteria that the checker can see and the defects that only the code shows.
  Resolved: **inherited gap** and **discovered gap** have different consequences. Also qualify a gap as
  readiness, completion, or INVEST.
- "artifact" meant two unrelated things: the durable record of a depth election in `jira-workflow`, and a
  research output in `deep` (a meaning fixed in `deep-artifact.sh`). Resolved: a bare **artifact** is
  `jira-workflow`'s. `deep`'s is always **research artifact**. Qualify it outside a plugin-scoped
  discussion.
- "guard" and "gate" both mean a check that can refuse. Resolved: a **gate skill** permits or refuses the
  next step of a piece of work. The **guard** is a mod hook that refuses a Jira create call. `jira-work`
  also uses "guard" for its amendment check: call that one the amendment guard, and the mod's hook the
  issue-type guard.
- "handoff" meant both the in-session continuation from gate to engine and the standalone re-invocation of
  the engine. Resolved: **handoff** is any in-session continuation between the two. Standalone invocation
  is the fallback path, and it pays a re-read.
- "chain" meant both the parent links of an issue and the saved steps of `jira-start --through merge`.
  Resolved: **chain** is the parent links. The saved steps are the **merge chain**.
- "depth" meant both the planning depth of a depth election and the research depth of a `deep` run.
  Resolved: qualify it as depth election or research depth.
