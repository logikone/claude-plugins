Sprint 12 Review (2026-04-14 – 2026-04-28)

  Planned:     8 issues  |  37 pts
  Completed:   6 issues  |  30 pts
  Carryover:   2 issues  |   7 pts
  Velocity:    30 pts (81% completion)

  3-sprint avg velocity: 31 pts
  Delta from avg: -1 pts (-3%)

## Issue Breakdown

### Done (6 issues, 30 pts)
- DEMO-891  — README fixes for onboarding section (XS, 1 pt) — jsmith
- DEMO-1234 — Fix payment processor routing (M, 3 pts) — jsmith
- DEMO-1001 — Add retry policy to webhook handler (L, 5 pts) — kchen
- DEMO-1015 — Refactor metrics emitter to support OTLP (XL, 8 pts) — kchen
- DEMO-1042 — Add audit log for permission changes (L, 5 pts) — rpatel
- DEMO-1055 — Tune rate limiter for /v1/auth (XL, 8 pts) — rpatel

### In Progress (2 issues, 7 pts) — Carryover
- DEMO-1050 — Queue polling timeout under load (S, 2 pts) — jsmith [no commits in sprint]
- DEMO-1060 — Vendor notification webhook support (L, 5 pts) — kchen [partially complete]

## Retrospective Signals
- **No-commit issues**: DEMO-1050 sat in In Progress all sprint with zero commits — flag as potential blocker or scope creep on jsmith's plate.

No other signals fired:
- Carryover count (2) is at threshold, not above; completion rate (81%) is above the 75% floor.
- Velocity delta (-3%) is well within the 20% band around the 3-sprint average.
- No backward (Done → In Progress) transitions observed.
- Both XL stories (DEMO-1015, DEMO-1055) completed; no oversized-story split needed.

## Velocity History
| Sprint | Velocity |
|--------|----------|
| 9      | 33 pts   |
| 10     | 28 pts   |
| 11     | 32 pts   |
| 12     | 30 pts   |

3-sprint trailing average (S9–S11): 31 pts. Sprint 12 landed 1 pt under trend — steady delivery.
