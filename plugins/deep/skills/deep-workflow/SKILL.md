---
name: deep-workflow
description: >
  Use when the user asks to "research X and build me an agent", "walk me through
  researching X", "I want a skill for X", "do the full research workflow on X", or
  wants a guided end-to-end run from a subject to a finished plugin component.
  Classifies the subject, plans the research, runs it with a gate at each step,
  and ends by offering to scaffold one component grounded in all of it.
version: 0.1.0
argument-hint: "<subject> [--live] [--depth standard|comprehensive] [--resume <slug>]"
allowed-tools: ["Bash", "Read", "Write", "Skill", "WebSearch"]
---

# deep:deep-workflow

Orchestrate a whole research run: classify the subject, ask what it is for, plan
the artifacts, research them one at a time behind gates, then offer to generate a
component grounded in every one of them.

The run lives in a manifest on disk, so it survives a cleared session — and,
just as importantly, survives its own sub-skills. This skill invokes
`deep-profession`, `deep-research`, and `deep-generate` through the `Skill` tool
rather than restating them. `Skill` returns no value: it loads the sub-skill's
instructions into this conversation. Two rules follow, and both are load-bearing:

1. Sub-skills are invoked with `--in-workflow`, so their own cache prompt and
   scaffold offer stay out of the run. This skill gates both itself.
2. After every sub-skill returns, **re-read the manifest** before deciding
   anything. The sub-skill just spent a long stretch of context on its own steps;
   the manifest, not recall, is the authority on what the run is and what is left.

## Invocation

```
/deep:deep-workflow "Software Architect"
/deep:deep-workflow "distributed systems consensus" --live
/deep:deep-workflow "Trauma Surgeon" --depth comprehensive
/deep:deep-workflow --resume software-architect
```

Arguments:
- Required: the subject as free text — a profession or a topic, unless
  `--resume` is given. Invoked bare, with neither, do not guess: run Step 1's
  resume check, and if it turns up nothing, ask what to research and continue
  from Step 2 with the answer
- `--live` — augment with live web search. `WebSearch` is a deferred tool —
  load its schema via `ToolSearch` (`ToolSearch({query: "select:WebSearch"})`)
  before the first call. The invoked research skills carry the same note
- `--depth standard|comprehensive`
- `--resume <slug>` — continue an in-progress run

`--resume` is mutually exclusive with a subject **and** with `--depth` and
`--live`. A resumed run takes its subject, classification, goal, depth, and live
setting from the manifest. One run has one depth: honoring a flag mid-run would
research the first artifacts at one depth and the rest at another while the
manifest recorded only one of them.

```
ERROR: --resume takes its subject from the manifest. Drop the subject argument.
```

```
ERROR: --resume takes its depth and live setting from the manifest.
Drop --depth / --live.
```
Stop, in either case, before writing anything.

## Step 0 — Load Config

```bash
DC="${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh"
DA="${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh"
DW="${CLAUDE_PLUGIN_ROOT}/scripts/deep-workflow.sh"
OUTPUT_DIR=$(bash "$DC" output-dir)
```

**For a fresh run only**, resolve depth and live. `DEPTH_FLAG` and `LIVE_FLAG`
are the invocation's own `--depth` and `--live` arguments, empty if not given —
set them from the invocation before this step:

```bash
DEPTH=$(bash "$DC" resolve-depth "$DEPTH_FLAG")
LIVE=$(bash "$DC" resolve-live "$LIVE_FLAG")
```

Pass an empty string for a flag the user did not give. `resolve-depth` exits 2 on
anything but `standard` or `comprehensive`.

**Under `--resume`, do not resolve either one** — the manifest already holds
them, and the flags are rejected above. Step 1 reads them off the run.

Every `deep-workflow.sh` subcommand exits 2 if `jq` is missing. On exit 2 from
Step 0 or Step 1, report the message and stop — nothing has been written yet.

## Step 1 — Resume Check

```bash
bash "$DW" list
```

One tab-separated line per in-progress run: slug, subject, done/total.

**With `--resume <slug>`:** the slug *is* `RUN_ID` — Step 5 is the only other
place it gets assigned, and a resumed run never reaches Step 5. Then
`bash "$DW" read "$RUN_ID"`. On exit 1 there is no such
run. There is also no subject to offer — `--resume` and a subject are mutually
exclusive, and a slug does not reliably invert into the subject that produced
it. So list what does exist and ask for a subject rather than guessing one:

```
No run found for "<slug>".

Runs in progress:
  <slug>  —  <subject>  (<done>/<total> artifacts)

○  Resume one of those instead
○  Start a fresh run — tell me the subject
○  Cancel
```

"Resume one of those instead" asks which slug, then enters the `--resume` path
for it, exactly as the option below does.

If `list` printed nothing, drop the middle block and the first option.

On success, take `DEPTH` and `LIVE` from the manifest:

```bash
RUN_JSON=$(bash "$DW" read "$RUN_ID")
DEPTH=$(printf '%s' "$RUN_JSON" | jq -r '.depth')
LIVE=$(printf '%s' "$RUN_JSON" | jq -r '.live')
```

`RUN_JSON` holds the manifest's *contents*. Step 8's `MANIFEST` holds its
*path* — two different things, so they get two different names.

Print the run's subject, goal, depth, live setting, and artifact list, then **go
straight to Step 6.** Stages 2 through 5 are already recorded in the manifest;
re-asking them would either duplicate the questions or contradict the run.

**Without `--resume`, if `list` printed any runs**, show them and ask:

```
You have research runs in progress:

  <slug>  —  <subject>  (<done>/<total> artifacts)

○  Resume <slug>
○  Start a new run on "<subject>"     — or, with no subject argument,
                                        "Start a new run — tell me the subject"
○  Cancel
```

**"Resume <slug>" enters the `--resume` path, in full.** Set `RUN_ID` to that
slug, read the manifest, take `DEPTH` and `LIVE` from it, and go to Step 6 —
exactly as if `--resume <slug>` had been passed. Step 0 resolved depth and live
for what it assumed was a fresh run, and those values do not apply to a run that
already recorded its own. If the user passed `--depth` or `--live` on this
invocation, say so and drop them:

```
This run was created at <manifest depth> depth, live search <on|off>.
Resuming keeps those; --depth / --live apply only to a new run.
```

If `list` printed nothing, continue to Step 2.

## Step 2 — Classify the Subject

Decide whether the subject is a **profession** (a role a person holds — Software
Architect, Trauma Surgeon, Venture Capitalist) or a **topic** (a subject matter —
consensus algorithms, database indexing, agent frameworks). A profession gets a
full profile: persona, blueprint, and checklists. A topic gets a research report.

Show the call and confirm it. Never silently route:

```
"<subject>" looks like a <profession|topic>, so the primary artifact would be a
<profession profile|research report>.

○  That's right
○  No — treat it as a <topic|profession>
○  Cancel
```

The user's answer wins. Record it as the run's `kind`.

## Step 3 — Ask the End Goal

Ask before any research, so the plan serves the component being built:

```
What should this research produce?

○  Agent — an agent definition grounded in this research
○  Skill — a SKILL.md that applies it
○  Reference — a reference document
○  Not sure yet — research first, decide at the end
```

Then ask where it should land. Offer `Plugin` **only** when
`.claude-plugin/marketplace.json` exists at the project root:

```
Where should the component go?

○  Plugin — plugins/<name>/ (one option per discovered plugin)
○  This project — .claude/ (committed; your team gets it)
○  Just me — ~/.claude/ (personal, available in every project)
○  Another directory — I'll give you a path
○  Display only — don't write anything
○  Decide later
```

"Decide later" and "Not sure yet" both record `null`, and `deep-generate` asks at
Stage 8. Everything else is recorded and passed through, so the user is not asked
twice — but only if it is recorded in the shape `deep-artifact.sh component-path`
accepts. There are exactly five `kind` values, and `name` means something
different in each:

| Option shown | `kind` | `name` |
|---|---|---|
| Plugin | `plugin` | the plugin's directory name, e.g. `deep` |
| This project | `project` | `null` |
| Just me | `user` | `null` |
| Another directory | `path` | **the directory itself**, absolute or repo-relative |
| Display only | `none` | `null` |
| Decide later | `null` | `null` |

Record nothing else. A `kind` of `directory`, or a path stored under a key named
`path` or `dir`, makes `component-path` exit 2 at Stage 8 — after every research
pass has run — and the user gets asked the destination question a second time.

## Step 4 — Propose the Research Plan

The primary artifact follows from Step 2: a profession gets a profile, a topic
gets a report. Supporting artifacts are always reports.

**Propose at most three supporting reports**, derived from the subject *and* the
goal type — an agent needs different supporting depth than a reference document.
This proposal is the point of the skill; a user who already knew the right five
supporting topics would not need an orchestrator.

Say the count out loud, because every supporting report is a full research pass
and two more gates:

```
Research plan for "<subject>" (<depth> depth, live search <on|off>):

  1. <subject> — <profession profile|research report>   [primary]
  2. <supporting topic> — research report               [supporting]
  3. <supporting topic> — research report               [supporting]

That's N artifacts. Each one gets a gate before and after.

○  Approve the plan
○  Edit it — add, remove, or reword artifacts
○  Just the primary artifact
○  Cancel
```

Three is a proposal ceiling, not a limit: on "Edit it" the user may add as many
as they want. Loop on "Edit it" until they approve.

## Step 5 — Write the Manifest

Derive the run id from the primary subject and build the manifest:

```bash
RUN_ID=$(bash "$DA" slug "<subject>")
bash "$DW" init "$RUN_ID" "$MANIFEST_JSON"
```

`MANIFEST_JSON` has this shape. `artifacts[].id` values are assigned here, in
order, starting at `a1`; `path` is `null` until an artifact is done:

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
  "created_at": "<now>",
  "updated_at": "<now>",
  "artifacts": [
    {
      "id": "a1",
      "kind": "profession",
      "subject": "Software Architect",
      "slug": "software-architect",
      "status": "pending",
      "path": null,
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

Timestamps are `date -u +%Y-%m-%dT%H:%M:%SZ`. Slugs come from
`bash "$DA" slug "<subject>"` — never hand-written. There is no `component`
field yet; Stage 9 adds it if a component gets generated.

**On exit 3**, a run is already in flight on this slug. Do not overwrite it —
and do **not** fall through to Step 1's generic prompt, whose "Start a new run"
option would come straight back here and exit 3 again, forever. `init` archives
only a `complete` predecessor; an `in_progress` one has no force path, by
design. Offer the three things that actually resolve it:

Read the counts off the manifest first — `bash "$DW" read "$RUN_ID"` — since at
this point only `RUN_ID` is assigned:

```
A run is already in progress for "<subject>" (<done>/<total> artifacts).

○  Resume it — pick up where it left off
○  Discard it and start over — I'll move the manifest aside first
○  Cancel
```

- **Resume it** — enter the `--resume` path for that slug, as Step 1 describes.
- **Discard it and start over** — print the exact command and let the user run
  it, then retry `init`:

  ```
  mv <manifest path> <manifest path>.abandoned
  ```

  Get `<manifest path>` from `bash "$DW" path "$RUN_ID"`. Do not move it
  yourself: it is the only record of work the user may still want.

On exit 2, report the message and stop.

## Step 6 — The Research Loop

One artifact per pass. This loop is **not** a shell loop — every pass contains
user gates and a `Skill` invocation, neither of which can happen inside a
subshell. Each pass is a fresh turn of the conversation.

Start each pass by asking for the next artifact — capture it once, in one
invocation, and read the fields out of the variable:

```bash
ARTIFACT=$(bash "$DW" next "$RUN_ID"); RC=$?
ID=$(printf '%s' "$ARTIFACT" | jq -r '.id')
KIND=$(printf '%s' "$ARTIFACT" | jq -r '.kind')
SUBJECT=$(printf '%s' "$ARTIFACT" | jq -r '.subject')
SLUG=$(printf '%s' "$ARTIFACT" | jq -r '.slug')
```

**`RC` of 1** means either the plan is exhausted or the manifest is gone.
Re-read it with `bash "$DW" read "$RUN_ID"`: if that succeeds, the plan is
exhausted — go to Step 7. If it also fails, report the manifest as missing
and stop, without printing a completion. Do not run `next` twice, once to
test and once to read, and do not paste its JSON back into a quoted
assignment: a subject containing an apostrophe — "Children's Book
Illustrator" — would break the quoting.

### 6.1 Pre-gate

Check for an existing artifact first — this skill owns the cache decision, which
is why the sub-skills run with `--in-workflow`.

A hit is **not** simply `check` exiting 0. `check` reports that the JSON exists
and parses. For a report that is the same as complete, because `deep-research`
writes it in one pass. For a profile it is not: `deep-persona` invoked standalone
leaves a valid profile carrying only a `persona` block. Recording that as done
would generate a component from a profile with no blueprint and no checklists,
with no error anywhere. So:

```bash
if [ "$KIND" = "profession" ]; then
  TARGET=$(bash "$DA" path profile "$SLUG")
  if GENERATED_AT=$(bash "$DA" check "$TARGET") \
     && jq -e 'has("persona") and has("blueprint") and has("checklists")' \
          "$TARGET" >/dev/null 2>&1; then
    HIT=yes
  else
    HIT=no
  fi
else
  TARGET=$(bash "$DA" path report "$SLUG")
  if GENERATED_AT=$(bash "$DA" check "$TARGET"); then HIT=yes; else HIT=no; fi
fi
```

Keep `check`'s output: it prints the artifact's `generated_at`, which the hit
prompt below needs. Do not `stat` the file and never guess the date.

`check` prints the raw field — `2026-09-04T13:22:01Z`, or the literal `unknown`
when the key is absent. Show just the date part in the prompt, to match every
other prompt in the plugin, and show `unknown` as-is.

A profile missing any of the three blocks is a miss. The sub-skill then runs and
regenerates **every** block, so a partial profile comes back complete. It does
not selectively fill the gaps: `deep-profession`'s Step 4 writes the base
profile with `write`, which replaces the whole file, and its Step 5 then
regenerates persona, blueprint, and checklists unconditionally. That is safe
here — the artifact ends complete either way — and it is why `deep-profession`
under `--in-workflow` must never short-circuit on its own cache check. The cache
decision is made here, once.

On a miss:

```
Next up (<n> of <total>): <subject>  —  <profession profile|research report>

○  Research it
○  Skip it
○  Edit its scope — reword the subject
○  Stop the run
```

On a hit, replace "Research it" with two options:

```
Next up (<n> of <total>): <subject>  —  <profession profile|research report>
An artifact already exists (generated <GENERATED_AT>).

○  Use the existing artifact
○  Regenerate it
○  Skip it
○  Edit its scope — reword the subject
○  Stop the run
```

- **Use the existing artifact** — `bash "$DW" mark "$RUN_ID" "$ID" done "$TARGET"`,
  then go to 6.4. Invoke nothing.
- **Regenerate it** — continue to 6.2 with `--refresh`.
- **Research it** — continue to 6.2 without `--refresh`.
- **Skip it** — `bash "$DW" mark "$RUN_ID" "$ID" skipped "" "skipped by request"`,
  then continue the loop.
- **Edit its scope** — ask for the new wording, re-derive the slug with
  `bash "$DA" slug`. Read this artifact's `note` off `$ARTIFACT` before you
  touch anything: `mark` overwrites `.note` with the reason whenever the reason
  is non-empty, and the reworded replacement must carry this artifact's `kind`
  and `note` forward or the manifest loses its one `primary` artifact with no
  error anywhere. `mark` the old artifact `skipped` with the reason, `add` the
  reworded one — passing the captured `kind` and `note` — and re-enter the loop:

  ```bash
  NOTE=$(printf '%s' "$ARTIFACT" | jq -r '.note // empty')
  bash "$DW" mark "$RUN_ID" "$ID" skipped "" "<reason>"
  REWORDED_JSON=$(jq -nc --arg k "$KIND" --arg s "<new subject>" \
    --arg g "<new slug>" --arg n "$NOTE" \
    '{kind: $k, subject: $s, slug: $g, status: "pending", path: null}
     + (if ($n | length) > 0 then {note: $n} else {} end)')
  bash "$DW" add "$RUN_ID" "$REWORDED_JSON"
  ```

  `add` appends, so say where it landed:

  ```
  Reworded. It'll run last, after the other <n> artifacts.
  ```

  The reworded artifact does **not** take the old one's slot. Append-only keeps
  ids monotonic and keeps the manifest an append-log of what the run decided, in
  the order it decided — but a user who just reworded the artifact in front of
  them will otherwise expect it to run next.
- **Stop the run** — go to the stop path at the end of this section.

### 6.2 Invoke

Use the `Skill` tool. For `kind: profession`:

```
deep:deep-profession "<subject>" --depth <depth> [--live] --in-workflow [--refresh]
```

For `kind: report`:

```
deep:deep-research "<subject>" --depth <depth> [--live] --in-workflow [--refresh]
```

Pass `--live` only when `LIVE` is `true`. Pass `--refresh` only when the pre-gate
said regenerate. Then follow the sub-skill's steps through to its terminal
summary.

### 6.3 Record

The sub-skill's last line is `ARTIFACT: <path>`. Record it:

```bash
bash "$DW" mark "$RUN_ID" "$ID" done "<the path from the ARTIFACT: line>"
```

`mark` normalizes the path to repo-relative. If the sub-skill printed no
`ARTIFACT:` line, it produced nothing usable:

```bash
bash "$DW" mark "$RUN_ID" "$ID" skipped "" "no artifact produced"
```

Say so at the review gate and continue the loop.

If `mark` exits 2, the id is not in the manifest and the run state is
inconsistent. Report it and stop **without further writes** — do not guess an id.

### 6.4 Re-anchor

```bash
bash "$DW" read "$RUN_ID"
```

Re-read the manifest, per Rule 2 — it, not recall, is the authority on what
this run is, what remains, and what the goal was.

### 6.5 Review gate

```
<subject> — done.
  Saved to: <path>
  <one-line summary of what the artifact contains>

Progress: <done>/<total> artifacts

○  Continue
○  Regenerate this artifact
○  Add a follow-up topic
○  Stop the run
```

- **Continue** — loop.
- **Regenerate this artifact** — go back to 6.2 with `--refresh`, then 6.3 and
  6.4, then return to this gate. Do **not** set the artifact back to `pending`
  and do not go through `next`: this gate already holds the id, kind, and
  subject, and re-entering through the pre-gate would find the artifact just
  written in cache and ask the cache question the user just answered.
- **Add a follow-up topic** — ask for it, then:

  ```bash
  NEW_ID=$(bash "$DW" add "$RUN_ID" "$FOLLOWUP_JSON")
  ```

  where `FOLLOWUP_JSON` — named apart from this step's `ARTIFACT`, which holds
  the artifact currently being worked — is
  `{"kind":"report","subject":"...","slug":"...","status":"pending","path":null,"note":"supporting"}`
  with the slug from `bash "$DA" slug`. `add` assigns and prints the id. Then
  loop — `next` will reach it. This is the only way the plan grows after Step 4.
- **Stop the run** — the stop path, below.

### The stop path

The manifest stays `in_progress`. Print the exact command to come back to:

```
Stopped. <done>/<total> artifacts complete.
Resume with: /deep:deep-workflow --resume <run_id>
```

Stop.

## Step 7 — Synthesis

The loop ended because `next` exited 1: nothing is pending.

```bash
bash "$DW" paths "$RUN_ID"
```

One absolute path per `done` artifact.

```
Research complete for "<subject>".

  <n> artifacts done, <m> skipped

  <path>
  <path>

○  Continue to generating a component
○  Add another topic
○  Stop here
```

"Add another topic" calls `add` exactly as 6.5 does and re-enters Step 6.

"Stop here" takes the stop path from Step 6: the manifest stays `in_progress`
and the exact `--resume` command gets printed. It does **not** fall through to
Step 9 — the user declined to finish, and a run marked `complete` would drop out
of `list`. A resumed run with nothing pending lands straight back at this gate.

## Step 8 — Offer Generation

Skip this step entirely if no artifact is `done` — there is nothing to ground a
component in. Go to Step 9 and say so.

```
Ready to build the <agent|skill|reference|component> from this research?

  Grounded in <n> artifacts: <primary subject> plus <n-1> supporting reports.

○  Generate it
○  Not now — I'll run deep:deep-generate later
```

On "Generate it", get the manifest path from the script first — `output_dir` may
be configured relative or absolute, so never assemble it by hand:

```bash
MANIFEST=$(bash "$DW" path "$RUN_ID")
```

Then invoke `deep:deep-generate` through the `Skill` tool:

```
deep:deep-generate --from-manifest <the path MANIFEST holds>
```

`deep-generate` reads the
run's `goal.type` and `goal.destination` and skips the questions Step 3 already
answered — but its own show-and-confirm gate still runs. This skill does not
bypass it.

Its last line is `COMPONENT: <path>`, or `COMPONENT: none` when nothing was
written. Keep it for Step 9 — like `ARTIFACT:`, it exists because `Skill`
returns no value. Re-read the manifest before doing anything with it.

On "Not now", print the command so it can be run later.

## Step 9 — Complete

Mark the run complete **only if at least one artifact is `done`**:

```bash
bash "$DW" complete "$RUN_ID" "<the path from the COMPONENT: line>"
```

Pass the path only when `deep-generate` reported one. `COMPONENT: none`, no
`COMPONENT:` line at all, and "Not now" are all the same case: run
`bash "$DW" complete "$RUN_ID"` with no second argument and leave `component`
unset.

A run that reached the end with nothing researched stays `in_progress`, so
`list` still offers it and `--resume` still works.

```
Run complete: <subject>
  Classification: <profession|topic>
  Depth: <depth>  |  Live search: <yes|no>
  Artifacts: <n> done, <m> skipped
  Component: <path written|not generated>
  Manifest: <the path `bash "$DW" path "$RUN_ID"` printed>
```

Read `Component:` off the manifest you just wrote — `jq -r '.component // "not
generated"'` — not off recall. `deep-generate` is a long sub-skill and this
summary is printed after it.

The manifest is kept — it is the run's audit record. Starting a fresh run on the
same subject archives it rather than deleting it. `.deep-workflow/` is a
reasonable `.gitignore` entry for anyone who does not want run state committed.

## Error Handling

| Situation | What to do |
|---|---|
| `jq` missing (any script exits 2 with that message) | report it and stop; nothing has been written |
| `init` exits 3 | a run is in flight on that slug — offer Step 5's three options: resume it, set the manifest aside with the printed `mv`, or cancel. Never Step 1's generic prompt, whose "start a new run" returns here |
| `--resume` with no manifest (`read` exits 1) | report it, list the runs that do exist, ask for a subject — a slug does not invert |
| `--resume` with `--depth` or `--live` | report the conflict and stop; the manifest owns both |
| Sub-skill produced no `ARTIFACT:` line | `mark` it `skipped` with the reason, surface it at 6.5, continue |
| `mark` exits 2 | the manifest is inconsistent — report and stop without further writes |
| `next` exits 1 (Step 6) | re-read the manifest with `bash "$DW" read "$RUN_ID"`; if that also fails, report the manifest as missing and stop — do not proceed to Step 7 as if the plan had exhausted normally |
| Step 8 with zero `done` artifacts | skip the generate offer, print the summary, leave the run `in_progress` |
| User stops mid-run | manifest stays `in_progress`; print the exact `--resume` command |
| `component-path` exits 2 inside `deep-generate` | that skill re-asks its destination; the run is unaffected |
| `deep-generate` printed no `COMPONENT:` line | `complete` the run with no component; the summary says "not generated" |
