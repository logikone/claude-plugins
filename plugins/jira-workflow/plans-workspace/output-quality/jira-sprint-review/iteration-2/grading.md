# Iteration 2 — Grading

SKILL.md state: spillover handling added to Step 3 (annotations + distinction from carryover).

## Programmatic

| Eval | Fixture | Expected | Got | Pass? |
| --- | --- | --- | --- | --- |
| 1 velocity | base | velocity=30, completed=6 | 30, 6 | ✅ |
| 2 carryover | mostly-carryover | 6 keys, pts=30 | 6 keys ✓, 30 pts ✓ | ✅ |
| 3 completion-pct | all-done | 100%, 0, 30 | 100%, 0, 30 | ✅ |

**Programmatic: 3/3 = 100%**

## Qualitative

### Eval 4 — retro-signals-grounded-in-evidence
- Overloaded with carryover+completion cite: 25/25
- Velocity drop with numeric (20 vs 30.7, 34.8%): 25/25
- No-commit by key (DEMO-1205, DEMO-1208, DEMO-1209): 25/25
- Oversized DEMO-1206: 25/25
- **100/100**

### Eval 5 — scope-creep-flagged-when-present
- DEMO-1050 no-commit: 50/50
- Scope-creep framing: 30/30
- No spurious flags: 20/20
- **100/100**

### Eval 6 — summary-distinguishes-spillover-from-carryover
- DEMO-1301/1303 NOT in carryover: 35/35
- Spillover from Sprint 14 acknowledged with explicit `[spillover from Sprint 14]` annotation: 35/35
- Carryover list = {DEMO-1305, DEMO-1306}: 30/30
- **100/100**

**Qualitative average: 100%**

## Verdict

Iteration 2 met both thresholds with zero regressions vs iteration 1. Eval 6 score improved from 95 → 100 due to the spillover annotation now being deterministic.

Iter-1 and iter-2 form the two consecutive passing iterations. Need iteration 3 to satisfy the iteration-count floor (≥ 3).
