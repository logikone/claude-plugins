# jira-create — Output Quality Iteration Log

Layer 4 (`plans/04-output-quality.md`) convergence work for the `jira-create`
skill. The skill drafts a Jira issue body from a free-form user prompt; the
output text IS the deliverable, so this loop measures that text against
programmatic + qualitative assertions and edits SKILL.md when assertions fail.

## Convergence target

Per team-lead spec (and aligned with `plans/04-output-quality.md`):
- programmatic_pass_rate ≥ 95%
- qualitative_pass_rate ≥ 70%
- two consecutive iterations clean, no regression on held-over assertions
- minimum 3 iterations, capped at 6

## Iteration 0 — Setup

### Fixtures authored

- `fixtures/base/` — clear story prompt (rate limit, pagination), full project
  context, modified files, candidate epics. Exercises happy path.
- `fixtures/edge-vague-prompt/` — sparse one-liner forcing the skill to infer
  type and resist fabricating a fake repro.
- `fixtures/edge-bug-with-repro/` — concrete bug report; tests that the skill
  selects the Bug template (no AC section) and preserves the repro.
- `fixtures/edge-epic-link/` — must select an epic from a fixture set, both
  with explicit `--epic` and via inferred-from-prose ("the SSO initiative").

### evals.json — 6 prompts, 5 programmatic + 3 qualitative assertions

Programmatic:
1. `has-required-sections-for-type` — header_exists, type-aware
2. `body-format-matches-type` — regex, type-aware
3. `story-points-honor-tshirt-scale` — value_in_set ⊆ {XS, S, M, L, XL}
4. `uses-markdown-formatting-not-wiki` — regex_negative on `* ` bullets / `*bold*`
5. `length-under-2000-chars` — length_under

Qualitative:
1. `is-AC-or-repro-testable-and-specific`
2. `is-the-title-summary-a-concrete-change`
3. `is-the-type-choice-justified`

### Intentional deviations from team-lead spec (with citations)

1. **`uses-adf-not-pure-markdown` → `uses-markdown-formatting-not-wiki`.**
   Team-lead asked for ADF check. SKILL.md (lines 82–84) and `references/conventions.md`
   §"Jira Comment / Description Markup" (the declared single source of truth)
   both explicitly require markdown style — `-` bullets, `**bold**`, fenced code,
   markdown links — NOT ADF. Asserting ADF would penalize correct skill output.
   Reframed to assert the skill uses markdown style (and is NOT using older
   Jira-wiki style with `*` bullets / single-asterisk bold, which `references/issue-templates.md`
   ambiguously suggests but conventions.md overrides).

2. **`is-the-priority-justified` → `is-the-type-choice-justified`.** No template
   in `references/issue-templates.md` has a Priority field, and SKILL.md never
   surfaces priority. The corresponding judgment call the skill *does* make is
   issue-type inference (Story vs Bug vs Task vs Epic). Reframed accordingly so
   the assertion measures real skill behavior.

3. **Per-type assertion gating.** Bug template has no AC; AC-related assertions
   would auto-fail any Bug eval (~33% of evals) regardless of skill quality.
   Each eval declares `expected_type`, and assertions are evaluated against the
   type-appropriate template. `body-format-matches-type` and
   `has-required-sections-for-type` use a per-type rubric.

### Mechanism for each iteration N ≥ 1

1. Dispatch 6 general-purpose subagents in parallel (one per eval), each with:
   - inlined SKILL.md body (current iteration version)
   - inlined fixture context
   - the eval prompt
   - explicit non-interactive instructions: produce ONLY the Step-4 draft, no
     pickers, no questions, no MCP calls, no preamble
2. Capture each output to `iteration-N/eval-K-output.md`.
3. Score programmatic assertions inline (regex/header/length checks).
4. Score qualitative assertions inline (judgment per rule).
5. Aggregate to `iteration-N/benchmark.json`.
6. If thresholds not cleared: name the failing assertions + offending excerpts,
   propose a minimal SKILL.md edit, apply it, log here.
7. If thresholds cleared two iterations in a row (and ≥ 3 iterations done):
   convergence.

---

## Iteration 1 — Baseline (no SKILL.md edits)

Programmatic: 28/30 = **93.3%** (below 95% threshold)
Qualitative: 18/18 = **100%** (above 70% threshold)

### Failures

- eval-1 (Story, rate-limiting): `length-under-2000-chars` FAIL (2132 chars)
- eval-2 (Story, pagination): `length-under-2000-chars` FAIL (2285 chars)

Both failures are the same pattern: Story drafts pile on AC items
(6–7 each, plus dedicated edge-case bullets) and dual `## Notes` sections.
Bug drafts and shorter Stories all clear length.

### Edit applied (minimal, addresses named failures only)

`SKILL.md` Step 3 — added a paragraph after the Jira-formatting line
reading: "Keep the draft tight. Target a total body under 2000 characters.
Cap Acceptance Criteria at 3–5 items; pick the criteria that gate the
work, not every conceivable edge case. Additional edges belong in a
grooming follow-up or a sub-issue, not in the initial draft. The same
brevity rule applies to Notes — one short paragraph or a few bullets,
not a discussion."

`agent-brief.md` mirrors the same rule so iteration-2 subagents see it.

---

## Iteration 2 — After brevity edit

Programmatic: 30/30 = **100%**
Qualitative: 18/18 = **100%**
Regressions vs iter1: none.

Both length failures from iter1 fixed without breaking any other assertion.
Story drafts now run 1175–1775 chars (was 2132–2285); AC lists trimmed to
3–5 items; Notes consolidated to one short section.

No edits this iteration.

---

## Iteration 3 — Confirm convergence

Programmatic: 30/30 = **100%**
Qualitative: 18/18 = **100%**
Regressions vs iter2: none.

Lengths: 1410–1731 chars across all 6 evals. Bug, Story, and edge-case
fixtures all stable. Vague-prompt fixture (eval-3) still uses
`[needs more info]` markers and does not fabricate repro steps.

No edits this iteration.

---

## Convergence

✅ **Converged at iteration 3.**

- Iteration count ≥ 3 (ran 3).
- Two consecutive clean iterations (iter2 + iter3 both 100%/100%).
- No regression on held-over assertions.
- Programmatic pass rate ≥ 95% (achieved 100%).
- Qualitative pass rate ≥ 70% (achieved 100%).

### Material change

One minimal edit to `plugins/jira-workflow/skills/jira-create/SKILL.md`:
appended a "Keep the draft tight" paragraph to Step 3 capping Acceptance
Criteria at 3–5 items and targeting a body under 2000 characters. This
addressed the only failure mode observed in iteration 1 (Story drafts
running 2100–2300 chars from exhaustive AC enumeration). All other
behaviors — Bug-template handling, vague-prompt resilience, epic
inference, markdown formatting compliance, T-shirt point scale — were
already correct in baseline.

### Files written

- `evals.json` (eval prompts + assertion definitions)
- `agent-brief.md` (subagent instructions, kept in sync with SKILL.md)
- `fixtures/{base,edge-vague-prompt,edge-bug-with-repro,edge-epic-link}/context.md`
- `iteration-{1,2,3}/eval-{1..6}-output.md` (subagent outputs)
- `iteration-{1,2,3}/grading.json`
- `iteration-{1,2,3}/benchmark.json`

