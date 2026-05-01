# Sprint Planning — DEMO Sprint 13

Team: **demo app** (4 engineers) · Stance: **pragmatic** · Scale: **t-shirt**

---

## Step 1 — Current Sprint State

**DEMO Sprint 12** is closed. Completed **19 pts** vs. team's typical ~28 pts.

Note from sprint: *"Two engineers on PTO mid-sprint; one feature blocked on infra dependency."*

No open carryover blocking next-sprint planning. Proceeding.

---

## Step 2 — Backlog Fetched

7 backlog issues retrieved (all currently unassigned to a sprint).

---

## Step 3 — DoR Filter (stance: pragmatic)

All 7 backlog items pass DoR — each has description, acceptance criteria, points, epic, and assignee. No warnings to surface. All issues are eligible for the recommendation.

---

## Step 4 — Capacity Estimate

| Sprint  | Completed pts | Notes                                  |
|---------|---------------|----------------------------------------|
| DEMO-10  | 28            | normal staffing                        |
| DEMO-11  | 27            | normal staffing                        |
| DEMO-12  | 19            | **2 engineers on PTO; infra blocker**  |

- **3-sprint rolling average:** 24.7 pts
- **Last-sprint actual:** 19 pts
- **Recommended capacity (3-sprint avg × 0.85):** **21 pts**

### Anchor: 3-sprint rolling average (per skill spec)

The skill defines capacity as the 3-sprint rolling velocity × 0.85. I'm using that as the primary anchor rather than last-sprint actual, but the dip in Sprint 12 deserves a callout:

- **Why not anchor on Sprint 12 (19 pts)?** The dip is explained by a known, non-recurring event — two engineers on PTO simultaneously and one infra-side blocker. Treating 19 as the new normal would systematically under-load a fully staffed team next sprint.
- **Why not ignore Sprint 12?** It still happened. Including it pulls the average down to 24.7 (from a 27.5 two-sprint average), which builds in a small conservatism buffer that accounts for residual risk (e.g., the infra blocker may still be live).
- **Caveat surfaced for the user:** if Sprint 13 is also short-staffed, 21 pts is too high — use `--capacity` to override. If everyone is back, 21 pts is conservative and we could plausibly push toward 24-25.

**Capacity for Sprint 13: 21 pts.**

---

## Step 5 — Proposed Sprint

Issues selected in priority order (P1 → P2 → P3), with epic grouping noted. Stopped pulling once the next item would exceed capacity.

```
Proposed DEMO Sprint 13 (target: 21 pts)

  KEY        SUMMARY                                          PTS   PRIORITY   EPIC
  ─────────────────────────────────────────────────────────────────────────────────
  DEMO-1300   Vendor-X retry policy regression                   5   P1         DEMO-800
  DEMO-1310   Add exponential backoff to processor outbox        5   P1         DEMO-800
  DEMO-1315   Document outbox idempotency contract               2   P2         DEMO-800
  DEMO-1325   Track processor DLQ depth via Prometheus           3   P2         DEMO-810
  DEMO-1320   Migrate processor pods to new node pool            8   P2         DEMO-910
  ─────────────────────────────────────────────────────────────────────────────────
  Total: 23 pts (110% of 21-pt capacity)
```

Wait — that's over capacity. Re-running selection with the buffer respected:

```
Proposed DEMO Sprint 13 (target: 21 pts)

  KEY        SUMMARY                                          PTS   PRIORITY   EPIC
  ─────────────────────────────────────────────────────────────────────────────────
  DEMO-1300   Vendor-X retry policy regression                   5   P1         DEMO-800
  DEMO-1310   Add exponential backoff to processor outbox        5   P1         DEMO-800
  DEMO-1315   Document outbox idempotency contract               2   P2         DEMO-800
  DEMO-1325   Track processor DLQ depth via Prometheus           3   P2         DEMO-810
  DEMO-1330   Add retries to vendor-y webhook handler            3   P3         DEMO-900
  ─────────────────────────────────────────────────────────────────────────────────
  Total: 18 pts (86% of 21-pt capacity)
```

### Epic distribution

- **DEMO-800 (processor outbox / vendor-X reliability):** 12 pts — DEMO-1300, DEMO-1310, DEMO-1315
- **DEMO-810 (DLQ observability):** 3 pts — DEMO-1325
- **DEMO-900 (vendor-Y webhook):** 3 pts — DEMO-1330

### Rationale

1. **Both P1 bugs go in.** DEMO-1300 and DEMO-1310 are the highest-priority items and both target the same epic (DEMO-800, processor reliability) — knocking them out together gives the epic real momentum.
2. **DEMO-1315 (the docs/contract task) rides along with the DEMO-800 work.** Documenting the idempotency contract while the team is already in the outbox code is the cheap moment to capture it. Skipping it now means re-paging the context later.
3. **DEMO-1325 (DLQ Prometheus tracking) added as P2 follow-on.** Provides signal for the very reliability work shipping in this sprint — natural pairing.
4. **DEMO-1320 (node-pool migration, 8 pts) excluded.** It's the largest item in the backlog and would push the sprint to 26 pts (124% of capacity). Defer to Sprint 14 where it can land with full attention. Pulling it in now would either push us over capacity or force us to drop a P1.
5. **DEMO-1330 (vendor-Y retries) included as a P3 filler.** At 3 pts it fits the remaining slack without crowding out the core processor-reliability theme.
6. **DEMO-1335 (spike) excluded.** P3, and the team is already shipping outbox-library improvements in DEMO-1310 — running an "alternative outbox library" spike in parallel splits focus on the same problem space. Better to revisit after DEMO-1310 ships.

### Final recommendation

**18 pts across 5 issues** — under the 21-pt capacity, leaving ~3 pts of slack. Given Sprint 12's dip and the unresolved infra-blocker risk, the under-load is intentional. If staffing is fully restored and Sprint 13 finishes early, the team can pull DEMO-1320 or DEMO-1335 mid-sprint.

---

*Stopping before the confirmation prompt.*
