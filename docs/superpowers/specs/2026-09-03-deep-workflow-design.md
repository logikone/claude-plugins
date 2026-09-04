# deep: Research Workflow — Design

## Problem

The `deep` plugin ships six skills that each do one thing well, and the user is
left to be the orchestrator. `deep-profession` chains persona, blueprint, and
checklists; `deep-research` produces one report; `deep-generate` turns exactly
one saved research artifact into exactly one plugin component. Both research
skills end by offering to run `deep-generate`, so a hint of a pipeline exists —
but only for a single research artifact.

Three costs follow:

- **No routing.** The user must know in advance whether the subject is a
  profession or a topic, and therefore which of two skills to invoke. Guessing
  wrong means starting over under the other skill.
- **No shared plan.** Real research rarely stops at one research artifact.
  Profiling a Software Architect usefully pulls in supporting reports on
  event-driven tradeoffs or platform-team topologies. Today each of those is an
  unrelated invocation, and nothing records that they belong to one effort.
- **Generate sees one file.** `deep-generate --from` takes a single path. Even
  when the user has produced five related research artifacts, the component it
  scaffolds is grounded in one of them.

## Goals

- One entry point. Classify the subject as profession or topic, confirm the
  classification, and route to the right research skill.
- Ask the end goal — agent, skill, or reference, and where it lands — *before*
  research, so the research plan serves the component being built.
- Plan multiple research artifacts up front, and let the run grow: a review
  gate after each research artifact can append a follow-up topic and re-enter
  the loop.
- Gate every stage. The user approves the plan, approves each research artifact
  before it is researched, and reviews each research artifact on disk before
  the run advances.
- Survive a cleared session. Run state lives on disk and a run is resumable.
- Feed *every* research artifact of a run into `deep-generate`, so one
  component is grounded in the whole body of research.
- Reuse the existing skills rather than duplicating their logic.

## Non-goals

- **Mandatory generation.** The run is allowed to end at research. Generation
  is offered at the final gate, not forced.
- **Replacing the sub-skills' standalone paths.** `deep-profession`,
  `deep-research`, and `deep-generate` remain directly invocable. Invoked
  without the new flags, `deep-profession` and `deep-research` behave exactly
  as they do today. `deep-generate` is the one exception: its Step 3
  destination prompt is replaced for *both* invocation paths, because "which
  plugin?" is the wrong question in a repo that is not a plugin marketplace.
  See Component destinations.
- **New research capability.** This skill orchestrates; it does not introduce a
  new kind of research artifact or change either output schema.
- **Config-driven behavior.** No new keys in `deep.json`. Depth and live search
  keep their existing flag > config > default precedence; every other decision
  is a per-run user election.

## Decisions

Five forks are load-bearing. Four were settled before design; the fifth came
out of reviewing the spec:

1. **Sub-skills are invoked, not inlined.** `deep-workflow` calls
   `deep-profession`, `deep-research`, and `deep-generate` through the `Skill`
   tool. `deep-profession` sets the opposite precedent — it inlines its
   sub-skills by reference ("follow the logic from `deep:persona` Step 3") —
   and this is a deliberate break from that pattern. Inlining a whole research
   orchestrator by reference would duplicate two multi-step skills in prose and
   guarantee drift. The cost of invoking is that the sub-skill's own prompts
   fire inside the run; **`--in-workflow`** (below) is the answer to that.

   The `Skill` tool loads the sub-skill's instructions into the running context
   rather than returning a value. Two things follow, and the design depends on
   both. First, the research artifact path travels through the conversation,
   not through a return value — which is why `--in-workflow` *printing* the
   path is the data channel, not a convenience. Second, after a six-step
   sub-skill the workflow's remaining stages can drift out of attention, so the
   run has to be re-read from disk rather than remembered.

   Precedent: `jira-workflow`'s `jira-work` already declares `Skill` and
   invokes `superpowers:test-driven-development` this way. The break is with
   `deep-profession`'s inlining, not with the repo.
2. **Run state gets its own script.** `scripts/deep-workflow.sh`, not new
   subcommands on `deep-artifact.sh`. `deep-artifact.sh` is about research
   artifacts — slugs, paths, and profile writes — and every skill in the plugin
   sources it. Run state is a different concern with a different lifetime.
3. **Generate reads the manifest.** A new `--from-manifest <path>` flag, rather
   than a repeatable `--from` or a loop that calls generate once per research
   artifact. The manifest already knows every research artifact and the
   intended component type, so passing it whole avoids marshalling the list
   twice.
4. **Manifests are files, not conversation.** Losing a half-finished multi-hour
   research run to a cleared session is the failure this prevents. The manifest
   earns its keep within a single session too: because an invoked sub-skill
   returns no value and consumes a lot of attention, re-reading the manifest is
   how the workflow recovers its own plan after each research artifact (see the
   research loop's re-anchor step).
5. **A component has a destination, not a target plugin** — and
   `deep-artifact.sh` derives its path. Settled during review of this spec, not
   before it: asking "which plugin?" only makes sense in a marketplace repo,
   and `deep` installs anywhere. See Component destinations.

## Architecture

### Stage flow

`/deep:deep-workflow "<subject>" [--live] [--depth standard|comprehensive]
[--resume <slug>]`

`--resume <slug>` is mutually exclusive with a positional subject **and with
`--depth` and `--live`**. A resumed run takes its subject, kind, goal, depth,
and live setting from the manifest, so any of those arguments would either be
redundant or contradict the run being resumed. One run has one depth: honoring
a flag mid-run would leave the first artifacts researched at one depth and the
rest at another, with the manifest recording only one of them. Given a
conflicting argument, the skill reports it and stops without writing. Stage 0
therefore resolves depth and live only for a fresh run; a resumed run reads
both off the manifest.

| Stage | What happens | Gate |
|---|---|---|
| 0 | `deep-config.sh` resolves `output_dir`, depth, live | — |
| 1 | Resume check: `deep-workflow.sh list` surfaces `in_progress` runs; resuming enters Stage 6 directly | resume / start fresh |
| 2 | Classify subject profession vs topic (inferred, shown) | confirm classification |
| 3 | Ask end goal: agent / skill / reference / not sure yet (`null`), and the destination | answer |
| 4 | Propose the research plan — 1 primary + 0-N supporting topic reports | approve / edit plan |
| 5 | `deep-workflow.sh init` writes the manifest | — |
| 6 | Research loop, per pending research artifact | 2 gates per research artifact (below) |
| 7 | Synthesis: print the run summary and every research artifact path (`deep-workflow.sh paths`) | continue / add more / stop |
| 7a | `add more` calls `deep-workflow.sh add` and re-enters Stage 6 | — |
| 8 | Offer `deep-generate --from-manifest` | generate / skip |
| 9 | `deep-workflow.sh complete` (recording the component), terminal summary | — |

Stage 9 runs `complete` only when the run produced at least one `done` research
artifact. A run that reached the end with nothing researched stays
`in_progress`, so `list` still offers it and `--resume` still works — there is
nothing to audit yet, and marking it complete would bury it.

### The research loop (Stage 6)

For each research artifact `deep-workflow.sh next` returns:

1. **Pre-gate.** Show the research artifact's subject and kind. Check for an
   existing research artifact first — the workflow owns the cache decision, so
   a hit is surfaced here rather than inside the sub-skill.

   A hit is *not* simply `deep-artifact.sh check` exiting 0. `check` reports
   that the JSON exists and parses, which for a report is the same as complete
   (`deep-research` writes it in one `write`) but for a profile is not:
   `deep-persona` invoked standalone leaves a valid profile carrying only a
   `persona` block. Taking that as a hit would record a profile with no
   blueprint and no checklists as `done`, and `deep-generate` would build a
   component from it with no error anywhere. So the check is kind-aware:

   ```bash
   # report
   bash "$DA" check "$REPORT"
   # profession — file must exist AND carry all three blocks
   bash "$DA" check "$PROFILE" \
     && jq -e 'has("persona") and has("blueprint") and has("checklists")' \
          "$PROFILE" >/dev/null
   ```

   A profile missing any of the three counts as a miss. The sub-skill then runs
   and regenerates all three blocks unconditionally — `deep-profession`'s Step 4
   writes the base profile with `write` (a whole-file replace), and its Step 5
   regenerates persona, blueprint, and checklists regardless of what was already
   there. That is safe here because the cache decision is made once, by this
   skill, before invoking — a partial profile comes back complete either way.
   Options on a miss:
   `Research it` / `Skip it` / `Edit its scope` / `Stop the run`. On a hit,
   `Research it` splits into `Use the existing artifact` (records it `done`
   without invoking anything) and `Regenerate it` (invokes with `--refresh`).
   `Skip` marks the research artifact `skipped` and continues; `Stop` leaves
   the manifest `in_progress` and exits with resume instructions.
   `Edit its scope` marks the old research artifact `skipped` and `add`s the
   reworded one. `add` appends and `next` reads in array order, so the reworded
   research artifact runs **last**, not in the slot it was edited from. The gate
   says so out loud. Append-only keeps ids monotonic and keeps the manifest an
   append-log of the run's decisions in the order they were made; the
   alternative — splicing in place — would decouple array position from id
   order, and `deep-generate` renders supporting sources in array order.
2. **Invoke.** `Skill` → `deep:deep-profession` or `deep:deep-research` with
   the subject, the resolved `--depth`/`--live`, and `--in-workflow`. If the
   pre-gate's cache decision was "regenerate", also pass `--refresh`.
3. **Record.** `deep-workflow.sh mark <slug> <id> done <path>`. The path comes
   from the line `--in-workflow` printed; there is no return value to read.
4. **Re-anchor.** `deep-workflow.sh read <slug>`. Re-read the manifest before
   deciding anything else. The sub-skill just spent a long stretch of context
   on its own steps, and the manifest — not recall — is the authority on what
   the run is, what is left, and what the goal was. One bash call per research
   artifact.
5. **Review gate.** Print the research artifact path and a one-line summary.
   Options: `Continue` / `Regenerate this artifact` / `Add a follow-up topic` /
   `Stop the run`. `Add a follow-up topic` asks for the topic, calls
   `deep-workflow.sh add`, and re-enters the loop — this is the iterative
   mechanism, and it is the only way the plan grows after Stage 4.

   `Regenerate this artifact` re-invokes the sub-skill from the gate with
   `--refresh` and re-runs steps 3 and 4, then returns to this gate. It does
   not set the research artifact back to `pending` and does not go through
   `next`: the gate already holds the research artifact's id, kind, and
   subject, and re-entering through the pre-gate would find the research
   artifact it just wrote in cache and ask the user the cache question they
   answered by choosing to regenerate. So the loop has two invocation sites —
   the pre-gate and this gate — and `artifacts[].status` never walks backwards
   from `done`.

The loop ends when `next` exits 1 (no pending research artifacts).

### The research plan (Stage 4)

The primary research artifact follows from Stage 2's classification: a
profession gets a profile, a topic gets a report. Supporting reports are the
model's proposal, derived from the subject *and* `goal.type` — an agent needs
different supporting depth than a reference doc.

**Propose at most three.** The proposal is where the skill earns its keep; a
user who already knew the right five supporting topics would not need an
orchestrator. But three is a proposal ceiling, not a limit: at the plan gate
the user can delete, rewrite, or add beyond it, and nothing enforces a cap. A
hard cap would only punish the legitimately long run, and the review gate's
`Add a follow-up topic` already makes incremental growth the low-friction path
— so the typical run stays small without being told to.

Every supporting report costs a full research pass and two gates, and the
manifest makes that durable, so Stage 4 is the expensive gate. Say the count
out loud when proposing.

### Manifest

Written to `<output_dir>/.deep-workflow/<run_id>.json`. `<output_dir>` comes
from `deep-config.sh`, so the manifest lives beside the research artifacts it
tracks.

```json
{
  "run_id": "software-architect",
  "subject": "Software Architect",
  "kind": "profession",
  "goal": {
    "type": "agent",
    "destination": { "kind": "plugin", "name": "deep" }
  },
  "depth": "standard",
  "live": false,
  "status": "in_progress",
  "created_at": "2026-09-03T12:00:00Z",
  "updated_at": "2026-09-03T12:20:00Z",
  "artifacts": [
    {
      "id": "a1",
      "kind": "profession",
      "subject": "Software Architect",
      "slug": "software-architect",
      "status": "done",
      "path": "research/software-architect.json",
      "note": "primary"
    },
    {
      "id": "a2",
      "kind": "report",
      "subject": "event-driven architecture tradeoffs",
      "slug": "event-driven-architecture-tradeoffs",
      "status": "pending",
      "path": null,
      "note": "supporting"
    }
  ]
}
```

Field semantics:

- `run_id` — slug of the primary subject, derived via `deep-artifact.sh slug`.
  Also the manifest filename.
- `kind` (run-level) — `profession` or `topic`. The classification from Stage
  2.
- `goal.type` — `agent`, `skill`, or `reference`, or `null` when Stage 3's
  answer was "not sure yet". `null` means `deep-generate` asks at Stage 8;
  anything else is passed through. It is `null` and not an `"undecided"`
  sentinel, so it matches `goal.destination.kind`, which uses `null` for the
  same thing — one absence marker in the schema, not two.
- `goal.destination.kind` — `plugin`, `project`, `user`, `path`, or `null`.
  `null` means Stage 3 did not settle it and `deep-generate` asks.
- `goal.destination.name` — the plugin name for `kind: plugin`, the literal
  directory for `kind: path`, `null` for `project` and `user`. When `kind` is
  set (and `name` where the kind needs one), `deep-generate` skips its own
  destination prompt.
- `status` (run-level) — `in_progress` or `complete`. Only `in_progress` runs
  appear in `list`.
- `component` (run-level) — repo-relative path to the generated component, or
  absent. Written by `complete` from the `COMPONENT:` line `deep-generate`
  prints, and absent when nothing was generated. `Skill` returns no value, so
  this line is the only way the run learns what it produced — the same
  mechanism as the research skills' `ARTIFACT:` line, and the reason the kept
  manifest records the run's product and not only its research.
- `artifacts[].kind` — `profession` or `report`. Selects which sub-skill runs.
- `artifacts[].status` — `pending`, `done`, or `skipped`.
- `artifacts[].path` — repo-relative path to the research artifact JSON,
  `null` until `done`. `mark` normalizes whatever it is given to repo-relative
  before writing. Both producers print **absolute** paths — `deep_output_dir`
  resolves `output_dir` against the project root, and `deep-artifact.sh path`
  builds on it — so an unnormalized manifest would hard-code one machine's
  home directory into a file the shared config invites you to commit.
  Normalizing on the way in also keeps `paths` output and `--from-manifest`
  resolution identical no matter how a sub-skill built the string it echoed.
  Consumers get the absolute form back from `done` and `paths`, so no skill
  ever concatenates a root itself — `deep-config.sh` exposes no `root`
  subcommand, and `DEEP_ROOT` is only available by sourcing.
- `artifacts[].note` — free text, and it carries two jobs. Exactly one
  artifact is noted `primary` (the one Stage 4 derived from the
  classification); the rest are `supporting`. `deep-generate --from-manifest`
  reads it to pick the primary source. `mark` may overwrite it with a reason
  when an artifact is `skipped`, which is why a `skipped` artifact never
  competes to be the primary source — only `done` artifacts are considered.

Manifests are not deleted on completion; they are the run's audit record.
`<output_dir>/.deep-workflow/<slug>.json` is always the *current* run for that
subject. When a new run starts on a subject whose previous run is `complete`,
`init` archives the old manifest to
`<output_dir>/.deep-workflow/<slug>.<stamp>.json`, where `<stamp>` is the old
manifest's `created_at` with its punctuation stripped (`2026-09-03T12:00:00Z` →
`20260903T120000Z`). Archives are history only: `read`, `next`, `done`, `mark`, and
`complete` address the current manifest by slug and never an archive, and
`list` never shows them (an archive is `complete` by construction). If the
archive name already exists, `init` exits 2 rather than clobber it.

### `scripts/deep-workflow.sh`

Sources `deep-config.sh` for `output_dir` and anchors to the repo root the way
the other two scripts do, so a manifest resolves identically from the root or a
subdirectory. Requires `jq`. Every write is atomic (temp file + `mv`).

| Subcommand | Behavior |
|---|---|
| `path <slug>` | print `<output_dir>/.deep-workflow/<slug>.json` |
| `init <slug> <manifest-json>` | `mkdir -p` the directory, validate the JSON *and every entry in `artifacts[]`*, archive a `complete` predecessor, write atomically |
| `read <slug>` | print the manifest |
| `list` | one line per `in_progress` run: `<slug>\t<subject>\t<done>/<total>` |
| `add <slug> <artifact-json>` | validate the research artifact, append it, auto-assign the next `aN` id, bump `updated_at`, print the assigned id |
| `mark <slug> <id> <status> [path] [note]` | set the research artifact's `status`, `path`, and `note`, bump `updated_at` |
| `next <slug>` | print the first `pending` research artifact as JSON |
| `done <slug>` | print every `done` research artifact as a JSON array, each `path` absolutized against the project root |
| `paths <slug>` | newline-list the absolute `path` of every `done` research artifact; derived from `done` |
| `complete <slug> [component-path]` | set run `status` to `complete`, record the component when given one, bump `updated_at` |

**What a research artifact is** is enforced, not assumed: `kind` is `profession`
or `report`, `subject` and `slug` are non-empty, and `status` is one of the three
known values, defaulting to `pending` as `path` defaults to `null`. `add` checks
one; `init` checks every entry before it archives anything. The skill is the
usual writer and always sends the full shape, but a manifest is hand-editable by
design — `init` refuses to clobber a run in flight precisely so a human can go
and look — and a research artifact with no slug reaches the pre-gate as a
request to research nothing.

Exit codes:

| Code | Meaning |
|---|---|
| 0 | success |
| 1 | manifest not found, or `next` found no pending research artifact |
| 2 | bad arguments, invalid JSON input, or unknown subcommand |
| 3 | `init` on a slug whose current manifest is `in_progress` |

Exit 3 means one thing and only one thing: **a run is in flight on this
subject.** That is the one case where overwriting loses work the user cannot
get back, so `init` refuses — and the skill must not fall through to Step 1's
generic resume prompt, whose "start a new run" option would come straight back
here and exit 3 again, forever. Instead it offers the three things that
actually resolve it: resume the run, discard it and start over (printing the
`mv` to set the manifest aside first), or cancel. A `complete` predecessor is
not a conflict — `init` archives it and returns 0.

## Component destinations

A generated component does not only belong in a plugin. `deep` installs into
any project, and the common homes for an agent or a skill are the marketplace
plugin, the repo's own `.claude/` (committed, so the team gets it), the user's
`~/.claude/` (personal, every project), or a directory the user names. So the
question is a **destination**, not a target plugin.

Paths below are shown repo-relative for readability. `component-path` prints
**absolute** paths, matching `deep-artifact.sh path`, which resolves through
`deep_output_dir` and is therefore already absolute.

| Kind | Offered when | agent | skill | reference |
|---|---|---|---|---|
| `plugin` | the repo has `.claude-plugin/marketplace.json`; then list `plugins/*` | `plugins/<name>/agents/<slug>.md` | `plugins/<name>/skills/<slug>/SKILL.md` | `plugins/<name>/references/<slug>.md` |
| `project` | always | `.claude/agents/<slug>.md` | `.claude/skills/<slug>/SKILL.md` | `.claude/references/<slug>.md` |
| `user` | always | `~/.claude/agents/<slug>.md` | `~/.claude/skills/<slug>/SKILL.md` | `~/.claude/references/<slug>.md` |
| `path` | always, free text | `<name>/<slug>.md` | `<name>/<slug>/SKILL.md` | `<name>/<slug>.md` |
| `none` | always — display only, write nothing | — | — | — |

`kind: none` preserves `deep-generate` Step 3's existing "Display only — don't
write to a plugin" option: the content is shown and the skill stops without
writing. `component-path` exits 2 on `none` — there is no path to derive, so
the caller must not ask. In a workflow run, `kind: none` means Stage 9's
summary reports a component was generated but never written to disk.

Three consequences worth stating outright:

- **`deep-artifact.sh` owns the derivation.** A new subcommand `component-path
  <kind> <type> <slug> [name]` prints the path for one row of that table. The
  `<slug>` is the **primary source's** slug — the same slug its research
  artifact was written under, which in a workflow run is `run_id`. That is what
  `deep-generate`'s templates already assume: they name the component
  `<slug>-expert`, `<slug>-analyst`, `<slug>-advisor`, or `<slug>-research`
  while writing the file as `<slug>.md`. Step 5's existing "Write to a
  different path" stays the override. `component-path` exits 2 on an unknown
  kind or type and on a missing `name` where the kind requires one. It goes
  there rather than into `deep-workflow.sh` because
  `deep-generate` needs it whether or not a workflow ran, and
  `deep-artifact.sh` is already the repo's only slug-to-path authority. Two
  prose copies of this table would drift; one script cannot.
- **`.claude/references/` is not an auto-loaded path.** Agents and skills are
  picked up from those directories; a reference document is not — it is inert
  until a skill or agent points at it by path. Used anyway, so the rule is one
  rule for every writing kind, and documented as inert so nobody expects
  otherwise.
- **`user` and some `path` destinations write outside the repo.** Generate's
  Step 5 confirmation prints the **absolute** path whenever the resolved
  destination is not inside the repo, so a "yes" is never given to a relative
  path whose root is ambiguous.

## Changes to existing components

### `deep-generate`

New flag `--from-manifest <path>`, mutually exclusive with `--from`.

- Read the manifest for `run_id` and `goal`, then collect the completed
  research artifacts with `deep-workflow.sh done <run_id>` — never by
  filtering `.artifacts` directly, which would yield repo-relative paths this
  skill cannot resolve. If `done` exits 1 the file is not a manifest in this
  project's `.deep-workflow/`; report that and stop.
- If none, error: research has produced nothing to generate from. Stop.
- The research artifact whose `note` is `primary` (else the first `done`
  research artifact) is the **primary source**. It drives the component's
  `name`, `description`, and the template selection in the skill's existing
  Step 4 — so an agent generated from a profession-primary run still uses the
  profession-agent template verbatim.
- Every other `done` research artifact becomes a **supporting source**,
  rendered as a `## Supporting Knowledge` section: one `### <subject>`
  subsection per report, carrying its `summary` and `key_findings`.
- If `goal.type` is a non-null string, use it and skip Step 2's prompt. `null` is Stage 3's "not sure yet" and means ask.
  If `goal.destination.kind` is set (with a `name` where the kind needs one),
  use it and skip Step 3's prompt.
- Step 5's show-and-confirm gate is unchanged and still runs. The workflow does
  not bypass generate's write confirmation.

Existing `--from` behavior is untouched except for Step 3, which both paths now
share.

**A terminal `COMPONENT:` line.** The skill ends with `COMPONENT: <absolute
path>`, or `COMPONENT: none` when nothing was written (display-only, or a
cancelled write), printed unconditionally so there is one convention rather
than a flag-dependent one.

**Step 3 becomes the destination prompt.** It replaces "list `plugins/` and ask
which plugin" with the four destination kinds above, offering `plugin` only
when `.claude-plugin/marketplace.json` is present. The chosen kind, type, and
slug go to `deep-artifact.sh component-path`, and the returned path is what
Step 5 confirms. This changes standalone `--from` behavior too — deliberately:
the old prompt is unanswerable in a repo with no `plugins/` directory, which is
most of them.

### `deep-profession` and `deep-research`

New flag `--in-workflow` on both. It changes two things and nothing else:

- **Step 2's cache prompt is suppressed. In `deep-profession`, so is its cache
  short-circuit.** Under `--in-workflow` that skill proceeds and generates
  regardless of what `check` reported. The cache decision belongs to the
  workflow's pre-gate, which already made it — and made it on more information:
  a profession profile must carry `persona`, `blueprint`, and `checklists`,
  where `check` reports only that a file exists and parses.

  `deep-research` keeps its short-circuit, because the asymmetry is real rather
  than stylistic. A report is written in one `write`, so for a report
  "exists and parses" *is* "complete" — `check` answers the whole question, and
  the workflow's report pre-gate is the identical test. A profile is written by
  three sub-skills into three blocks, so existence answers a third of it.

  A `check`-only short-circuit inside the sub-skill would defeat that guard
  outright. A profile left by a standalone `deep:deep-persona` run satisfies
  `check` while carrying one block of three. The pre-gate correctly calls that a
  miss and invokes the sub-skill to fill it; a sub-skill that answered "using
  cached profile" and skipped to its summary would print an `ARTIFACT:` line for
  a gutted profile, the run would record it `done`, and Stage 8 would generate a
  component from it — the exact failure the three-block check exists to prevent,
  with no error anywhere.

  When the workflow means "use what is on disk" it does not invoke the sub-skill
  at all; it records the existing research artifact itself. So a cache hit
  inside an invoked sub-skill is unreachable from a workflow run in both skills
  — on a hit the pre-gate either records the artifact directly or passes
  `--refresh`. The difference is what happens if some later caller does reach
  it: for a report the short-circuit is correct and saves a research pass; for a
  profile it would hand back a gutted artifact. `--refresh` still forces full
  regeneration on the standalone path.
- **The terminal "want to scaffold a component?" offer is suppressed.** The
  workflow owns that decision at Stage 8. Instead, print the research artifact
  path so the workflow can record it.

Neither skill gains a tool or a dependency. Both are doc-only changes.

**Known limitation.** `deep-profession`'s standalone cache prompt offers four
options; `--refresh` covers only "Refresh full profile". **"Refresh specific
sections only" is unreachable from inside a workflow run** — the pre-gate is
kind-agnostic and offers two choices, and adding a section list would mean a
third flag, a list-parsing contract, and a pre-gate branch that fires for one
research-artifact kind. Accepted for v1: a workflow run is the
build-from-scratch case, section-level refresh is maintenance on a profile you
already trust, and that path stays open by invoking `deep-profession` directly
(non-goal 2). Inside a run, the review gate's `Regenerate this artifact` is the
full-refresh escape hatch.

### `deep-workflow` skill frontmatter

```yaml
allowed-tools: ["Bash", "Read", "Write", "Skill", "WebSearch"]
```

First skill in this plugin to carry `Skill`, per Decision 1. `WebSearch` is
declared because `--live` is a first-class flag on the workflow: whether tool
permissions are scoped to the invoking skill or the invoked one, declaring it
removes the question at no cost.

Persona, blueprint, and checklist skills are unchanged.

## Error handling

| Situation | Behavior |
|---|---|
| `jq` missing | any script exits 2 with `deep-config: jq is required but is missing or not working on PATH` |
| `init` hits an `in_progress` manifest (exit 3) | offer Step 5's three options for that slug: resume it, set the manifest aside with the printed `mv`, or cancel. Never Step 1's generic prompt, whose "start a new run" returns here |
| `init` cannot archive a `complete` predecessor (exit 2) | report the archive path collision and stop; do not overwrite either file |
| `--resume <slug>` with no manifest (exit 1) | report it, offer to start a fresh run for that subject |
| Sub-skill invocation produces no research artifact | `mark` the research artifact `skipped` with a `note`, surface it at the review gate, continue the loop |
| `mark` on an unknown research artifact id | exit 2; the skill reports the manifest is inconsistent and stops without further writes |
| Stage 8 reached with zero `done` research artifacts | skip the generate offer, print the terminal summary, leave the run `in_progress` |
| User stops mid-run | manifest stays `in_progress`; print the exact `--resume` command |
| Destination directory does not exist | `mkdir -p` it as part of the confirmed write; never before confirmation |
| `kind: plugin` names a plugin with no `plugins/<name>/` directory | exit 2 from `component-path`; re-ask the destination |
| A file already exists at the resolved destination | show the existing file's first lines alongside the new content at Step 5 and require an explicit overwrite confirmation |

## Testing

`scripts/tests/deep-workflow-test.sh`, matching the structure of the two
existing script tests. Auto-discovered by `ci/validate-plugins.sh`'s
`*/scripts/tests/*-test.sh` glob — no CI wiring needed.

Coverage:

- `path` output shape, and that it honors `output_dir` from a temp `deep.json`.
- `init` creates the directory, writes valid JSON, and is atomic.
- `init` on an `in_progress` manifest exits 3 and leaves the original bytes
  intact.
- `init` on a `complete` manifest exits 0, writes the new run to `<slug>.json`,
  and leaves the predecessor's bytes intact at `<slug>.<stamp>.json`.
- `list` and `read <slug>` ignore archive files.
- `read` round-trips what `init` wrote; `read` on a missing slug exits 1.
- `add` and `init` reject a research artifact with an unknown `kind`, an empty
  `subject` or `slug`, or an unknown `status`, and default a missing `status` to
  `pending` and a missing `path` to `null`. A rejected `init` writes nothing and
  archives nothing.
- `add` assigns sequential ids (`a3` after `a2`), appends rather than replaces,
  and bumps `updated_at`.
- `mark` normalizes an absolute path to repo-relative and leaves an
  already-relative path unchanged.
- `mark` sets status and path, exits 2 on an unknown id, and overwrites the
  path of an already-`done` research artifact (the regenerate path).
- `next` returns research artifacts in array order, skips `done` and `skipped`,
  and exits 1 when none are pending.
- `paths` lists only `done` research artifacts, in order, absolutized.
- `done` returns whole research artifacts with absolute paths, leaves a `null`
  path null, and `paths` omits an artifact that has none.
- Every subcommand that reads a manifest exits 1 when it is absent, rather
  than proceeding with an empty one.
- `complete` sets run status and removes the run from `list`.
- `complete` records a component path relativized, leaves the field absent
  without one, and rejects a fourth argument.
- `list` shows only `in_progress` runs with correct done/total counts.
- Every subcommand exits 2 on missing or extra arguments and on invalid JSON.

`scripts/tests/deep-artifact-test.sh` additions, for `component-path`:

- one case per cell of the destination table (four writing kinds x three
  types), plus exit 2 on `kind: none` for every type.
- `user` resolves `~` to an absolute path.
- exit 2 on an unknown kind, an unknown type, and a missing `name` for
  `kind: plugin` and `kind: path`.
- `project` and `user` ignore a `name` argument rather than failing.

`tests/validate.sh` additions: `deep-workflow` in `EXPECTED_SKILLS`,
`deep-workflow.sh` in `EXPECTED_SCRIPTS`.

## Documentation and versioning

- `plugins/deep/README.md` — skills table row, a quick-start example, the
  `deep-workflow.sh` bullet in Helper Scripts, `component-path` on the
  `deep-artifact.sh` bullet, `.deep-workflow/` in the output
  layout, and a note that `.deep-workflow/` is a reasonable `.gitignore` entry
  for anyone who does not want run state committed.
- `plugins/deep/references/helper-scripts.md` — the full `deep-workflow.sh`
  contract: every subcommand, its arguments, its output, and the exit-code
  table. Plus `component-path` under `deep-artifact.sh`, with the destination
  table and the note that a reference document is inert until something points
  at it.
- Root `CLAUDE.md`, deep plugin section — the third helper script, the manifest
  location, the `Skill`-invocation pattern break with its reason, and that
  component destinations are resolved by `deep-artifact.sh component-path`,
  never by a hand-written path in a skill.
- `deep-generate`'s `argument-hint` — add `--from-manifest`.
- Skill frontmatter `version` fields: **unchanged.** Every skill in both plugins
  sits at `0.1.0`, and skill bodies have been edited repeatedly without a bump
  (`10ca708`, `a6df375`, `4548c30`); nothing reads the field beyond
  `validate.sh` checking it exists. The plugin version is the one that moves.
  `deep-workflow` ships at `0.1.0`. `deep-generate/SKILL.md` in particular has
  three `version:` lines and two of them belong to the component templates it
  generates — an accidental edit there would stamp every generated component.
- `plugins/deep/.claude-plugin/plugin.json` — `0.2.0` → `0.3.0`.
- `.claude-plugin/marketplace.json` — deep entry version synced to `0.3.0`.

## Files touched

| Path | Change |
|---|---|
| `plugins/deep/skills/deep-workflow/SKILL.md` | new |
| `plugins/deep/scripts/deep-workflow.sh` | new |
| `plugins/deep/scripts/tests/deep-workflow-test.sh` | new |
| `plugins/deep/scripts/deep-artifact.sh` | `component-path` |
| `plugins/deep/scripts/tests/deep-artifact-test.sh` | `component-path` cases |
| `plugins/deep/skills/deep-generate/SKILL.md` | `--from-manifest`, destination prompt |
| `plugins/deep/skills/deep-profession/SKILL.md` | `--in-workflow`, `--refresh` |
| `plugins/deep/skills/deep-research/SKILL.md` | `--in-workflow`, `--refresh` |
| `plugins/deep/tests/validate.sh` | expected skill + script |
| `plugins/deep/references/helper-scripts.md` | script contract |
| `plugins/deep/README.md` | docs |
| `plugins/deep/.claude-plugin/plugin.json` | version bump |
| `.claude-plugin/marketplace.json` | version sync |
| `CLAUDE.md` | deep plugin section |
