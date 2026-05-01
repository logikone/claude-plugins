Sprint 14 Review (2026-05-12 – 2026-05-26)

  Planned:     10 issues  |  50 pts
  Completed:   4 issues   |  20 pts
  Carryover:   6 issues   |  30 pts
  Velocity:    20 pts (40% completion)

  3-sprint avg velocity: 30.7 pts
  Delta from avg: -10.7 pts (-34.8%)

## Issue Breakdown

### Done (4 issues, 20 pts)
- DEMO-1200 — Wire feature flag SDK into auth service (5 pts, L, rpatel)
- DEMO-1201 — Add admin role guard to settings endpoints (5 pts, L, kchen)
- DEMO-1202 — Migrate notifications to async worker (8 pts, XL, rpatel)
- DEMO-1203 — Bump dependency versions for CVE remediation (2 pts, S, jsmith)

### In Progress (3 issues, 18 pts) — carryover
- DEMO-1204 — Reorganize public API client wrapper (5 pts, L, kchen) [partially complete]
- DEMO-1206 — Backfill audit log for legacy permission events (8 pts, XL, rpatel) [partially complete]
- DEMO-1207 — Replace cron-based digest with event-driven (5 pts, L, kchen) [partially complete]

### To Do (3 issues, 12 pts) — carryover
- DEMO-1205 — Investigate elevated 500s in eu-west-1 (5 pts, L, jsmith) [no commits in sprint]
- DEMO-1208 — Add SSO provider config screen (2 pts, S, rpatel) [no commits in sprint]
- DEMO-1209 — Document new webhook signature scheme (5 pts, L, jsmith) [no commits in sprint]

## Retrospective Signals

- **Overloaded sprint**: 6 carryover items (threshold > 2) and 40% completion (threshold < 75%). Sprint was significantly over-committed.
- **Velocity drop**: 20 pts is 34.8% below the 3-sprint average of 30.7 pts (threshold > 20%).
- **No-commit issues**: DEMO-1205, DEMO-1208, DEMO-1209 — three carryover items never started during the sprint.
- **Oversized stories**: DEMO-1206 (XL, 8 pts) is incomplete — consider splitting before recommitting.
- **Assignee load imbalance**: rpatel carried 4 issues / 23 pts planned; jsmith finished only DEMO-1203 (2 pts) with three untouched items remaining.

## Velocity History

| Sprint | Velocity (pts) |
|--------|----------------|
| 11     | 32             |
| 12     | 30             |
| 13     | 30             |
| 14     | 20             |

3-sprint trailing average (S11–S13): 30.7 pts. Sprint 14 broke a stable trend with a 34.8% drop, driven by over-commitment (50 planned vs ~31 historical capacity) rather than a delivery failure on started work.
