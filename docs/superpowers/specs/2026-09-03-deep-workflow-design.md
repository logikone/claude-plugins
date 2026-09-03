# deep: Research Workflow — Design

## Problem

The `deep` plugin ships six skills that each do one thing well, and the user is
left to be the orchestrator. `deep-profession` chains persona, blueprint, and
checklists; `deep-research` produces one report; `deep-generate` turns exactly
one saved artifact into exactly one plugin component. Both research skills end by
offering to run `deep-generate`, so a hint of a pipeline exists — but only the
degenerate one-artifact case.

Three costs follow:

- **No routing.** The user must know in advance whether the subject is a
  profession or a topic, and therefore which of two skills to invoke. Guessing
  wrong means starting over under the other skill.
- **No shared plan.** Real research rarely stops at one artifact. Profiling a
  Software Architect usefully pulls in supporting reports on event-driven
  tradeoffs or platform-team topologies. Today each of those is an unrelated
  invocation, and nothing records that they belong to one effort.
- **Generate sees one file.** `deep-generate --from` takes a single path. Even
  when the user has produced five related artifacts, the component it scaffolds
  is grounded in one of them.

## Goals

- One entry point. Classify the subject as profession or topic, confirm the
  classification, and route to the right research skill.
- Ask the end goal — agent, skill, or reference, and which plugin — *before*
  research, so the research plan serves the component being built.
- Plan multiple artifacts up front, and let the run grow: a review gate after
  each artifact can append a follow-up topic and re-enter the loop.
- Gate every stage. The user approves the plan, approves each artifact before it
  is researched, and reviews each artifact on disk before the run advances.
- Survive a cleared session. Run state lives on disk and a run is resumable.
- Feed *every* artifact of a run into `deep-generate`, so one component is
  grounded in the whole body of research.
- Reuse the existing skills rather than duplicating their logic.

## Non-goals

- **Mandatory generation.** The run is allowed to end at research. Generation is
  offered at the final gate, not forced.
- **Replacing the sub-skills' standalone paths.** `deep-profession`,
  `deep-research`, and `deep-generate` remain directly invocable and behave
  exactly as they do today when invoked without the new flags.
- **New research capability.** This skill orchestrates; it does not introduce a
  new kind of research artifact or change either output schema.
- **Config-driven behavior.** No new keys in `deep.json`. Depth and live search
  keep their existing flag > config > default precedence; every other decision is
  a per-run user election.

## Decisions

Four forks were settled before design, and each is load-bearing:

1. **Sub-skills are invoked, not inlined.** `deep-workflow` calls
   `deep-profession`, `deep-research`, and `deep-generate` through the `Skill`
   tool. `deep-profession` sets the opposite precedent — it inlines its
   sub-skills by reference ("follow the logic from `deep:persona` Step 3") — and
   this is a deliberate break from that pattern. Inlining a whole research
   orchestrator by reference would duplicate two multi-step skills in prose and
   guarantee drift. The cost of invoking is that the sub-skill's own prompts fire
   inside the run; **`--in-workflow`** (below) is the answer to that.
2. **Run state gets its own script.** `scripts/deep-workflow.sh`, not new
   subcommands on `deep-artifact.sh`. `deep-artifact.sh` is about artifacts —
   slugs, paths, and profile writes — and every skill in the plugin sources it.
   Run state is a different concern with a different lifetime.
3. **Generate reads the manifest.** A new `--from-manifest <path>` flag, rather
   than a repeatable `--from` or a generate-once-per-artifact loop. The manifest
   already knows every artifact and the intended component type, so passing it
   whole avoids marshalling the list twice.
4. **Manifests are files, not conversation.** Losing a half-finished multi-hour
   research run to a cleared session is the failure this prevents.

## Architecture

### Stage flow

`/deep:deep-workflow "<subject>" [--live] [--depth standard|comprehensive] [--resume <slug>]`

| Stage | What happens | Gate |
|---|---|---|
| 0 | `deep-config.sh` resolves `output_dir`, depth, live | — |
| 1 | Resume check: `deep-workflow.sh list` surfaces `in_progress` runs | resume / start fresh |
| 2 | Classify subject profession vs topic (inferred, shown) | confirm classification |
| 3 | Ask end goal: agent / skill / reference / undecided, and target plugin | answer |
| 4 | Propose artifact plan — 1 primary + 0-N supporting topic reports | approve / edit plan |
| 5 | `deep-workflow.sh init` writes the manifest | — |
| 6 | Research loop, per pending artifact | 2 gates per artifact (below) |
| 7 | Synthesis: print the run summary and every artifact path (`deep-workflow.sh paths`) | continue / add more / stop |
| 8 | Offer `deep-generate --from-manifest` | generate / skip |
| 9 | `deep-workflow.sh complete`, terminal summary | — |

### The research loop (Stage 6)

For each artifact `deep-workflow.sh next` returns:

1. **Pre-gate.** Show the artifact's subject and kind. Check for an existing
   artifact with `deep-artifact.sh check` first — the workflow owns the cache
   decision, so a hit is surfaced here rather than inside the sub-skill. Options
   on a miss: `Research it` / `Skip it` / `Edit its scope` / `Stop the run`. On a
   hit, `Research it` splits into `Use the existing artifact` (records it `done`
   without invoking anything) and `Regenerate it` (invokes with `--refresh`).
   `Skip` marks the artifact `skipped` and continues; `Stop` leaves the manifest
   `in_progress` and exits with resume instructions.
2. **Invoke.** `Skill` → `deep:deep-profession` or `deep:deep-research` with the
   subject, the resolved `--depth`/`--live`, and `--in-workflow`. If the
   pre-gate's cache decision was "regenerate", also pass `--refresh`.
3. **Record.** `deep-workflow.sh mark <slug> <id> done <path>`.
4. **Review gate.** Print the artifact path and a one-line summary. Options:
   `Continue` / `Regenerate this artifact` / `Add a follow-up topic` /
   `Stop the run`. `Add a follow-up topic` asks for the topic, calls
   `deep-workflow.sh add`, and re-enters the loop — this is the iterative
   mechanism, and it is the only way the plan grows after Stage 4.

The loop ends when `next` exits 1 (no pending artifacts).

### Manifest

Written to `<output_dir>/.deep-workflow/<run_id>.json`. `<output_dir>` comes from
`deep-config.sh`, so the manifest lives beside the artifacts it tracks.

```json
{
  "run_id": "software-architect",
  "subject": "Software Architect",
  "kind": "profession",
  "goal": { "type": "agent", "target_plugin": "deep" },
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
- `kind` (run-level) — `profession` or `topic`. The classification from Stage 2.
- `goal.type` — `agent`, `skill`, `reference`, or `undecided`. `undecided` means
  Stage 8 asks; anything else is passed through to `deep-generate`.
- `goal.target_plugin` — plugin name or `null`. When set, `deep-generate` skips
  its own target-plugin prompt.
- `status` (run-level) — `in_progress` or `complete`. Only `in_progress` runs
  appear in `list`.
- `artifacts[].kind` — `profession` or `report`. Selects which sub-skill runs.
- `artifacts[].status` — `pending`, `done`, or `skipped`.
- `artifacts[].path` — repo-relative path to the artifact JSON, `null` until
  `done`.

Manifests are not deleted on completion; they are the run's audit record.

### `scripts/deep-workflow.sh`

Sources `deep-config.sh` for `output_dir` and anchors to the repo root the way
the other two scripts do, so a manifest resolves identically from the root or a
subdirectory. Requires `jq`. Every write is atomic (temp file + `mv`).

| Subcommand | Behavior |
|---|---|
| `path <slug>` | print `<output_dir>/.deep-workflow/<slug>.json` |
| `init <slug> <manifest-json>` | `mkdir -p` the directory, validate the JSON, write atomically |
| `read <slug>` | print the manifest |
| `list` | one line per `in_progress` run: `<slug>\t<subject>\t<done>/<total>` |
| `add <slug> <artifact-json>` | append an artifact, auto-assign the next `aN` id, bump `updated_at`, print the assigned id |
| `mark <slug> <id> <status> [path]` | set the artifact's `status` and `path`, bump `updated_at` |
| `next <slug>` | print the first `pending` artifact as JSON |
| `paths <slug>` | newline-list the `path` of every `done` artifact |
| `complete <slug>` | set run `status` to `complete`, bump `updated_at` |

Exit codes:

| Code | Meaning |
|---|---|
| 0 | success |
| 1 | manifest not found, or `next` found no pending artifact |
| 2 | bad arguments, invalid JSON input, or unknown subcommand |
| 3 | `init` on a slug whose manifest already exists |

Exit 3 is what makes resume explicit: `deep-workflow` never silently overwrites a
run in progress. On exit 3 the skill falls back to the Stage 1 resume prompt.

## Changes to existing components

### `deep-generate`

New flag `--from-manifest <path>`, mutually exclusive with `--from`.

- Read the manifest. Collect every artifact with `status: done`.
- If none, error: research has produced nothing to generate from. Stop.
- The artifact whose `note` is `primary` (else the first `done` artifact) is the
  **primary source**. It drives the component's `name`, `description`, and the
  template selection in the skill's existing Step 4 — so an agent generated from
  a profession-primary run still uses the profession-agent template verbatim.
- Every other `done` artifact becomes a **supporting source**, rendered as a
  `## Supporting Knowledge` section: one `### <subject>` subsection per report,
  carrying its `summary` and `key_findings`.
- If `goal.type` is set and not `undecided`, use it and skip Step 2's prompt. If
  `goal.target_plugin` is set, use it and skip Step 3's prompt.
- Step 5's show-and-confirm gate is unchanged and still runs. The workflow does
  not bypass generate's write confirmation.

Existing `--from` behavior is untouched.

### `deep-profession` and `deep-research`

New flag `--in-workflow` on both. It changes two things and nothing else:

- **Step 2 cache prompt is suppressed.** The workflow's pre-gate already asked.
  Under `--in-workflow`, a cache hit uses the cached artifact and prints one
  line; `--refresh` (also new, and meaningful only with `--in-workflow`) forces
  regeneration instead.
- **The terminal "want to scaffold a component?" offer is suppressed.** The
  workflow owns that decision at Stage 8. Instead, print the artifact path so the
  workflow can record it.

Neither skill gains a tool or a dependency. Both are doc-only changes.

### `deep-workflow` skill frontmatter

```yaml
allowed-tools: ["Bash", "Read", "Write", "Skill"]
```

First skill in this plugin to carry `Skill`, per Decision 1.

Persona, blueprint, and checklist skills are unchanged.

## Error handling

| Situation | Behavior |
|---|---|
| `jq` missing | `deep-workflow.sh` exits 2 with the same message the other scripts use |
| `init` hits an existing manifest (exit 3) | fall back to the Stage 1 resume prompt for that slug |
| `--resume <slug>` with no manifest (exit 1) | report it, offer to start a fresh run for that subject |
| Sub-skill invocation produces no artifact | `mark` the artifact `skipped` with a `note`, surface it at the review gate, continue the loop |
| `mark` on an unknown artifact id | exit 2; the skill reports the manifest is inconsistent and stops without further writes |
| Stage 8 reached with zero `done` artifacts | skip the generate offer, print the terminal summary, leave the run `in_progress` |
| User stops mid-run | manifest stays `in_progress`; print the exact `--resume` command |

## Testing

`scripts/tests/deep-workflow-test.sh`, matching the structure of the two
existing script tests. Auto-discovered by `ci/validate-plugins.sh`'s
`*/scripts/tests/*-test.sh` glob — no CI wiring needed.

Coverage:

- `path` output shape, and that it honors `output_dir` from a temp `deep.json`.
- `init` creates the directory, writes valid JSON, and is atomic.
- `init` on an existing manifest exits 3 and leaves the original bytes intact.
- `read` round-trips what `init` wrote; `read` on a missing slug exits 1.
- `add` assigns sequential ids (`a3` after `a2`), appends rather than replaces,
  and bumps `updated_at`.
- `mark` sets status and path, and exits 2 on an unknown id.
- `next` returns artifacts in array order, skips `done` and `skipped`, and exits
  1 when none are pending.
- `paths` lists only `done` artifacts, in order.
- `complete` sets run status and removes the run from `list`.
- `list` shows only `in_progress` runs with correct done/total counts.
- Every subcommand exits 2 on missing or extra arguments and on invalid JSON.

`tests/validate.sh` additions: `deep-workflow` in `EXPECTED_SKILLS`,
`deep-workflow.sh` in `EXPECTED_SCRIPTS`.

## Documentation and versioning

- `plugins/deep/README.md` — skills table row, a quick-start example, the
  `deep-workflow.sh` bullet in Helper Scripts, `.deep-workflow/` in the output
  layout, and a note that `.deep-workflow/` is a reasonable `.gitignore` entry
  for anyone who does not want run state committed.
- `plugins/deep/references/helper-scripts.md` — the full `deep-workflow.sh`
  contract: every subcommand, its arguments, its output, and the exit-code table.
- Root `CLAUDE.md`, deep plugin section — the third helper script, the manifest
  location, and the `Skill`-invocation pattern break with its reason.
- `plugins/deep/.claude-plugin/plugin.json` — `0.2.0` → `0.3.0`.
- `.claude-plugin/marketplace.json` — deep entry version synced to `0.3.0`.

## Files touched

| Path | Change |
|---|---|
| `plugins/deep/skills/deep-workflow/SKILL.md` | new |
| `plugins/deep/scripts/deep-workflow.sh` | new |
| `plugins/deep/scripts/tests/deep-workflow-test.sh` | new |
| `plugins/deep/skills/deep-generate/SKILL.md` | `--from-manifest` |
| `plugins/deep/skills/deep-profession/SKILL.md` | `--in-workflow`, `--refresh` |
| `plugins/deep/skills/deep-research/SKILL.md` | `--in-workflow`, `--refresh` |
| `plugins/deep/tests/validate.sh` | expected skill + script |
| `plugins/deep/references/helper-scripts.md` | script contract |
| `plugins/deep/README.md` | docs |
| `plugins/deep/.claude-plugin/plugin.json` | version bump |
| `.claude-plugin/marketplace.json` | version sync |
| `CLAUDE.md` | deep plugin section |
