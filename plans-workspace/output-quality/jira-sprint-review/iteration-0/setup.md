# Iteration 0 — Setup

No subagent dispatches. Establishes fixtures and evals.

## Fixtures

- `base/` — mixed sprint, 6 Done / 2 carryover, 30 pts velocity, DEMO-1050 no-commit candidate.
- `edge-all-done/` — 6 Done / 0 carryover, 30 pts, no flags.
- `edge-mostly-carryover/` — 4 Done / 6 carryover, 20 pts velocity vs 31 avg (-35%), trips overloaded + velocity_drop + no-commit (3) + oversized (DEMO-1206).
- `edge-spillover-from-prior/` — 5 Done (2 of which are spillover from Sprint 14) / 2 carryover, 26 pts vs 27 avg.

Each fixture has a co-located `expected.json` with ground-truth values used by graders.

## Evals (6 total)

| ID | Name | Kind | Fixture |
| --- | --- | --- | --- |
| 1 | velocity-matches-sum-of-completed-points | programmatic | base |
| 2 | carryover-correctly-identifies-not-Done-issues | programmatic | edge-mostly-carryover |
| 3 | completed-vs-planned-percentages-add-up | programmatic | edge-all-done |
| 4 | retro-signals-grounded-in-evidence | qualitative | edge-mostly-carryover |
| 5 | scope-creep-flagged-when-present | qualitative | base |
| 6 | summary-distinguishes-spillover-from-carryover | qualitative | edge-spillover-from-prior |

## Convergence

- Iteration floor: 3
- Iteration cap: 6
- Programmatic ≥ 95% (= 3/3 with 3 binary evals) on two consecutive iterations
- Qualitative ≥ 70% (avg score) on two consecutive iterations
- No regression on held-over assertions

## Notable a-priori expectation

Eval 6 (spillover) is expected to fail on iteration 1 because the current SKILL.md has no concept of spillover. The intended fix is a minimal SKILL edit adding spillover handling — not relaxing the eval.
