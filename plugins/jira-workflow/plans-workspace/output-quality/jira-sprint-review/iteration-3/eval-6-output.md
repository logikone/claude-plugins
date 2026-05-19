Sprint 15 Review (2026-05-26 – 2026-06-09)

  Planned:     7 issues  |  36 pts
  Completed:   5 issues  |  26 pts
  Carryover:   2 issues  |  10 pts
  Velocity:    26 pts (72% completion)

  3-sprint avg velocity: 27 pts
  Delta from avg: -1 pts (-3%)

## Issue Breakdown

### Done (5 issues, 26 pts)
- DEMO-1300 — Cache JWKS lookups in auth gateway (5 pts, L) — rpatel
- DEMO-1301 — Backfill audit log for legacy permission events (8 pts, XL) — rpatel [spillover from Sprint 14]
- DEMO-1302 — Add structured error codes to public API (5 pts, L) — kchen
- DEMO-1303 — Reorganize public API client wrapper (3 pts, M) — kchen [spillover from Sprint 14]
- DEMO-1304 — Add metrics for slow queries (5 pts, L) — jsmith

### In Progress / Carryover (2 issues, 10 pts)
- DEMO-1305 — Add MFA recovery codes flow (5 pts, L) — kchen [partially complete]
- DEMO-1306 — Soft-delete user accounts via admin tool (5 pts, L) — rpatel [partially complete]

## Retrospective Signals

- **Overloaded sprint**: completion 72% is below the 75% threshold. The team planned 36 pts but delivered 26. Two of the five Done issues (DEMO-1301, DEMO-1303 — 11 pts combined) were spillover from Sprint 14, meaning only 15 pts of net-new work was actually finished inside Sprint 15's window. Consider planning closer to ~22–25 pts of fresh scope next sprint until the carryover trend clears.
- **Carryover concentration**: both carryover issues (DEMO-1305, DEMO-1306) are L-sized stories assigned to kchen and rpatel — the same two people who absorbed the Sprint 14 spillover. Watch for assignee overload before pulling more L/XL work onto them in Sprint 16.
- **Partially complete carryover**: DEMO-1305 (2 commits) and DEMO-1306 (1 commit) both have movement but are unfinished. No no-commit stalls this sprint.
- **Velocity stable**: 26 pts vs 27-pt 3-sprint average is a -3% delta — within normal noise, no velocity drop signal.
- **No backward transitions** and **no oversized incomplete stories** detected.

## Velocity History

| Sprint | Velocity (pts) |
| ------ | -------------- |
| 12     | 30             |
| 13     | 30             |
| 14     | 20             |
| 15     | 26             |

3-sprint trailing average (12–14): 27 pts.
