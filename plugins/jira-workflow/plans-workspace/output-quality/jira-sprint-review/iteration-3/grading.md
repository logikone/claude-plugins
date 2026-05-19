# Iteration 3 — Grading

SKILL.md state: unchanged from iteration 2 (spillover handling already in place).

## Programmatic

| Eval | Fixture | Got | Pass? |
| --- | --- | --- | --- |
| 1 velocity | base | velocity=30, completed=6 | ✅ |
| 2 carryover | mostly-carryover | 6 keys ✓, 30 pts ✓ | ✅ |
| 3 completion-pct | all-done | 100%, 0, 30 | ✅ |

**Programmatic: 3/3 = 100%**

## Qualitative

### Eval 4 — retro-signals (mostly-carryover)
All 4 rubric criteria hit with explicit numeric evidence and issue keys (some agents added bonus signals like assignee load imbalance — not penalized). **100/100**

### Eval 5 — scope-creep (base)
DEMO-1050 flagged with scope-creep framing; no spurious flags; DEMO-1060 correctly distinguished as partially-complete. **100/100**

### Eval 6 — spillover (spillover-from-prior)
Both DEMO-1301 and DEMO-1303 annotated `[spillover from Sprint 14]`. The agent went further and reasoned about net-new vs. spillover work ("only 15 pts of net-new work was actually finished inside Sprint 15's window"). Carryover list correctly contains only DEMO-1305/1306. **100/100**

**Qualitative average: 100%**

## Verdict

Iteration 3 met both thresholds. No regressions vs. iter 2. Convergence achieved.
