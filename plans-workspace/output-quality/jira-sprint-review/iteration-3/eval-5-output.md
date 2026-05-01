Sprint 12 Review (2026-04-14 – 2026-04-28)

  Planned:     8 issues  |  37 pts
  Completed:   6 issues  |  30 pts
  Carryover:   2 issues  |  7 pts
  Velocity:    30 pts (81% completion)

  3-sprint avg velocity: 31 pts
  Delta from avg: -1 pt (-3%)

## Issue Breakdown

### Done (6 issues, 30 pts)
- DEMO-891  — README fixes for onboarding section (XS, 1 pt, jsmith)
- DEMO-1234 — Fix payment processor routing (M, 3 pts, jsmith)
- DEMO-1001 — Add retry policy to webhook handler (L, 5 pts, kchen)
- DEMO-1015 — Refactor metrics emitter to support OTLP (XL, 8 pts, kchen)
- DEMO-1042 — Add audit log for permission changes (L, 5 pts, rpatel)
- DEMO-1055 — Tune rate limiter for /v1/auth (XL, 8 pts, rpatel)

### In Progress — Carryover (2 issues, 7 pts)
- DEMO-1050 — Queue polling timeout under load (S, 2 pts, jsmith) [no commits in sprint]
- DEMO-1060 — Vendor notification webhook support (L, 5 pts, kchen) [partially complete]

## Retrospective Signals

- **No-commit issue**: DEMO-1050 sat in In Progress for the full sprint with zero commits — likely blocker or scope-creep displacement; investigate before re-committing next sprint.
- **Carryover within tolerance**: 2 carryover issues (threshold is >2) and 81% completion (threshold is <75%) — sprint was not overloaded by the rubric, but DEMO-1050's silence is the dominant signal.
- **Velocity steady**: 30 pts vs. 31-pt 3-sprint average (-3%); well within the 20% drop threshold.
- **No backward transitions** observed.
- **No oversized incomplete stories**: both XL items (DEMO-1015, DEMO-1055) shipped; no split needed.

## Velocity History

| Sprint | Velocity (pts) |
|--------|----------------|
|   9    |       33       |
|  10    |       28       |
|  11    |       32       |
|  12    |       30       |

3-sprint trailing average (S9–S11): 31 pts. Sprint 12 lands -1 pt below average — within normal variance.
