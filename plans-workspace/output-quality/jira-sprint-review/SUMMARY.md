# jira-sprint-review — Output Quality Convergence Summary

**Status:** Converged at iteration 3.

## Convergence criteria (from team-lead methodology)

- Iteration count ≥ 3 — **YES** (ran 3)
- Two consecutive iterations at programmatic ≥ 95% AND qualitative ≥ 70% — **YES** (all 3 iterations passed; iter-1+2 and iter-2+3 are both consecutive passing pairs)
- No regression on held-over assertions — **YES** (eval 6 improved 95→100 between iter-1 and iter-2; all other evals held at 100)
- Cap of 6 iterations — under cap

## Per-iteration scoring

| Iter | Programmatic | Qualitative | Notes |
| --- | --- | --- | --- |
| 0 | n/a | n/a | Setup only — fixtures + evals authored |
| 1 | 3/3 = 100% | 98.3% (100, 100, 95) | Eval 6 docked 5 pts: agent inferred spillover from `sprint_history` but used ambiguous "carried" terminology |
| 2 | 3/3 = 100% | 100% | After SKILL edit adding spillover guidance, eval 6 lifted to 100 |
| 3 | 3/3 = 100% | 100% | Held; agent even produced bonus net-new vs spillover reasoning |

## SKILL.md edit

One material edit to `plugins/jira-workflow/skills/jira-sprint-review/SKILL.md` between iter-1 and iter-2:

- **Step 3 (Issue Breakdown)** — added paragraph distinguishing **spillover** (Done issues whose `sprint_history` includes a prior sprint and the current one) from **carryover** (issues not Done at sprint end that roll forward). Added a formal `[spillover from Sprint N]` annotation alongside the existing `[no commits in sprint]` and `[partially complete]` annotations.

The edit is minimal — ~22 lines — and does not change any of the velocity / carryover / retrospective-signal semantics. It only formalizes a distinction the original SKILL was silent on.

## Fixtures

Four fixtures, each paired with `expected.json` ground-truth:

- `base/` — mixed sprint, 6 Done / 2 carryover, DEMO-1050 no-commit candidate
- `edge-all-done/` — 100% completion, no flags
- `edge-mostly-carryover/` — 60% carryover by points, trips overloaded + velocity_drop + no-commit (3) + oversized
- `edge-spillover-from-prior/` — 2 spillover issues (sprint_history includes Sprint 14 + 15)

## Eval suite

Six evals (3 programmatic, 3 qualitative). See `evals.json` for full rubric.

## Files of record

- `evals.json` — eval definitions and convergence config
- `fixtures/<name>/sprint.json` + `expected.json`
- `iteration-{0,1,2,3}/eval-{1..6}-output.md` — per-eval rendered skill outputs
- `iteration-{1,2,3}/grading.md` — graded scores per iteration
