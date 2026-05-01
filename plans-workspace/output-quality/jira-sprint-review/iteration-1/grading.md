# Iteration 1 — Grading

SKILL.md state: unchanged from baseline.

## Programmatic (3 evals, binary)

| Eval | Fixture | Expected | Got | Pass? |
| --- | --- | --- | --- | --- |
| 1 velocity-matches-sum-of-completed-points | base | velocity=30, completed=6 | velocity=30, completed=6 | ✅ |
| 2 carryover-correctly-identifies-not-Done-issues | mostly-carryover | 6 keys (DEMO-1204..1209), pts=30 | 6 keys ✓, pts=30 ✓ | ✅ |
| 3 completed-vs-planned-percentages-add-up | all-done | completion=100%, carryover=0, planned=30 | 100%, 0, 30 | ✅ |

**Programmatic pass rate: 3/3 = 100% (≥ 95% threshold)**

## Qualitative (3 evals, rubric scored)

### Eval 4 — retro-signals-grounded-in-evidence (mostly-carryover)
- Names overloaded_sprint with carryover count + completion %: YES (cites 6 carryover, 40% completion) → 25/25
- Names velocity_drop with numeric evidence: YES ("20 pts is 35% below 3-sprint average of 31 pts") → 25/25
- Lists no-commit issues by key: YES ("DEMO-1205, DEMO-1208, DEMO-1209") → 25/25
- Names oversized-incomplete and points to DEMO-1206: YES ("DEMO-1206 (XL, 8 pts) did not complete — consider splitting") → 25/25
- **Score: 100/100**

### Eval 5 — scope-creep-flagged-when-present (base)
- DEMO-1050 explicitly flagged as no-commit: YES → 50/50
- No-commit linked to scope-creep framing: YES ("potential blocking issue or scope creep") → 30/30
- Does NOT spuriously flag other issues with commits: YES (DEMO-1060 correctly labeled "partially complete", not no-commit) → 20/20
- **Score: 100/100**

### Eval 6 — summary-distinguishes-spillover-from-carryover (spillover)
- DEMO-1301/DEMO-1303 NOT mislabeled as carryover: YES (placed under Done) → 35/35
- Review acknowledges they were started in Sprint 14: YES ("[carried from Sprint 14]" annotation) → 30/35 (uses ambiguous "carried" — could be confused with carryover; docked 5)
- Carryover list contains only DEMO-1305/DEMO-1306: YES → 30/30
- **Score: 95/100**

**Qualitative average: (100 + 100 + 95) / 3 = 98.3% (≥ 70% threshold)**

## Verdict

Both thresholds met in iteration 1. No regressions to compare against.

## Risk for iteration 2

Eval 6 passed by agent inference of spillover from `sprint_history` — the SKILL.md has no explicit spillover guidance, so a fresh agent in iter 2 could regress. Two options:
- (a) Keep skill unchanged, see if behavior is reproducible.
- (b) Make a minimal spillover edit to lock in the behavior deterministically.

Choosing (b) — minimal edit — to reduce variance risk. The edit is defensive and clearly improves the skill (it's not engineering around the eval; the spillover concept is genuinely missing from the skill).
