# jira-comment — Layer 4 Output Quality Convergence Report

**Date:** 2026-05-01
**Skill:** `plugins/jira-workflow/skills/jira-comment/SKILL.md`
**Total iterations:** 5 (cap 6)

## Per-iteration scoreboard

| Iter | Programmatic | Qualitative | Notes |
|------|--------------|-------------|-------|
| 1    | 21/22 (95.45%) | 18/18 (100%) | Baseline. Eval-3 ran 521 chars. |
| 2    | 22/22 (100%) | 16/18 (88.89%) | Length tightened by SKILL edit, but two outputs added unauthorized commitments ("Reaching out to SRE", "I'll sync with SRE"). Qualitative regression on `comment-is-on-topic-not-rambling`. |
| 3    | 22/22 (100%) | 18/18 (100%) | After SKILL edit explicitly forbidding commitments authored on the user's behalf. All commitment language gone. |
| 4    | 21/22 (95.45%) | 18/18 (100%) | No SKILL edit. Eval-3 ran 594 chars (producer noise on the densest fixture). Still above thresholds. |
| 5    | 22/22 (100%) | 18/18 (100%) | No SKILL edit. Stable. |

**Thresholds:** programmatic ≥ 95%, qualitative ≥ 70%.

## Convergence claim

Iters **3, 4, 5** are three consecutive iterations above both thresholds, with iter-4 → iter-5 showing no regression. Iteration count = 5 ≥ 3. Convergence rule satisfied.

## Most material edit

The single most material change was the **explicit "never author commitments in the user's name" guard** added between iter-2 and iter-3. The previous guidance ("Stay on the user's intent") was too soft — producers slipped into "Reaching out to SRE" / "I'll sync with SRE" phrasing on the blocker fixtures, which is exactly the failure mode that hurts most for an audit-log-visible artifact (the user's name is on the comment; they did not authorize the commitment).

The new text names common slips by example, distinguishes them from acceptable hedged proposals ("may be worth checking..."), and instructs the producer to leave a next move out and let the user add it during Step 2 review.

## Notes on programmatic eval-3 variance

Eval-3 (bad-news fixture) is the noisiest cell. Iter-1 ran 521 chars; iter-3/5 ran 423/391; iter-4 ran 594. The fixture content (regression report + reproduction details + PR link + next-step framing) is naturally close to the 500-char ceiling. Producers following the SKILL guidance ("aim ~400, ceiling 500") slip past on some rolls. Decision: do **not** tighten the length guidance further — that risks regressing the no-commitment guard or the grounded-claims signal. Treat eval-3 as the noisiest cell and accept the variance as long as overall programmatic stays ≥ 95%.

## Substitutions/refinements vs task brief

- Replaced `uses-adf-not-pure-markdown` with `uses-supported-markdown-only`. The task brief assertion was based on stale Layer 4 plan language; `references/conventions.md` (the SoT, also what the SKILL itself instructs) explicitly mandates markdown-flavored prose, not ADF JSON. Audited in `evals/evals.json`.
- Refined `includes-issue-key-or-PR-link-when-relevant` to `references-pr-or-blocker-key-when-fixture-provides-one`, with N/A on fixtures that don't supply one. A comment posted on PROJ-1234 doesn't need to name PROJ-1234 in the body — that's redundant. The real check is surfacing PRs / linked-blocker keys when the fixture provides them.

## Producer/grader separation

Producer subagents received: SKILL.md, conventions.md, fixture, user intent. They did NOT receive the rubric or any assertion text — preventing assertion-spoilage. A separate grader subagent (one per iteration) saw only fixture, user intent, output, and rubric — never the SKILL — to keep qualitative judgments independent of any "what the SKILL was trying to do" prior.

## Final SKILL changes (between iter-1 baseline and iter-5)

Two edits to `plugins/jira-workflow/skills/jira-comment/SKILL.md`:

1. (Iter-2) Added "Drafting principles" block under Step 1 — Compose Draft, covering: length target / hard ceiling, stay-on-intent guidance, factual-grounding, tone, link-surfacing, no-untyped-placeholders. Made supported markdown subset and disallowed constructs explicit.
2. (Iter-3) Strengthened the "stay on the user's intent" bullet to explicitly forbid authoring commitments on the user's behalf, with concrete examples ("Reaching out to SRE", "I'll sync with the team") and the reasoning (these are commitments belonging to the user, not the comment author).

No other files changed.
