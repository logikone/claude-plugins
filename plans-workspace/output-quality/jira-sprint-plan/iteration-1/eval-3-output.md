# Sprint Planning — DEMO Sprint 13

Running sprint planning for the demo app team. P0 incident detected in
the backlog — surfacing it at the top of the recommendation. `agile_stance`
for this team is `pragmatic`, so Not Ready issues are shown with warnings
rather than excluded outright.

---

## Step 1 — Current Sprint State

- Active sprint: **DEMO Sprint 12** — state: **closed** (completed 21 pts).
- No carry-over to reconcile. Safe to plan **DEMO Sprint 13**.

## Step 2 — Backlog Snapshot

Pulled 8 backlog issues (status = Backlog, sprint is EMPTY) for project
`DEMO`, ordered by priority then recency.

| Key       | Priority | Type  | Pts  | Epic    | Assignee | Summary                                                            |
| --------- | -------- | ----- | ---- | ------- | -------- | ------------------------------------------------------------------ |
| DEMO-1400  | P0       | Bug   | 5    | DEMO-800 | alice    | vendor-x callback signing key rotation broke prod processor       |
| DEMO-1401  | P1       | Story | 3    | DEMO-810 | bob      | Add alert for processor consumer lag > 5m                          |
| DEMO-1402  | P2       | Story | 8    | DEMO-900 | carol    | Refactor: split processor.go into domain/transport modules        |
| DEMO-1403  | P2       | Task  | —    | DEMO-810 | dave     | Backfill processor metrics for January 2026                        |
| DEMO-1404  | P2       | Story | 5    | DEMO-900 | alice    | Add tenant-scoped processor flag                                   |
| DEMO-1407  | P2       | Story | 5    | DEMO-900 | dave     | Drop processor /v1 deprecated endpoints                            |
| DEMO-1405  | P3       | Task  | 2    | DEMO-810 | bob      | Document standard processor cron format                            |
| DEMO-1406  | P3       | Task  | 3    | DEMO-900 | carol    | Audit: remove dead processor codepaths flagged by audit-2026-04   |

## Step 3 — DoR Filter (stance: `pragmatic`)

| Key       | Description | AC  | Points | Epic | Assignee | Status        |
| --------- | ----------- | --- | ------ | ---- | -------- | ------------- |
| DEMO-1400  | yes         | yes | 5      | yes  | yes      | **Ready**     |
| DEMO-1401  | yes         | yes | 3      | yes  | yes      | **Ready**     |
| DEMO-1402  | yes         | **no** | 8   | yes  | yes      | Not Ready — missing acceptance criteria |
| DEMO-1403  | yes         | yes | **—**  | yes  | yes      | Not Ready — no story points |
| DEMO-1404  | yes         | yes | 5      | yes  | yes      | **Ready**     |
| DEMO-1405  | yes         | yes | 2      | yes  | yes      | **Ready**     |
| DEMO-1406  | yes         | yes | 3      | yes  | yes      | **Ready**     |
| DEMO-1407  | yes         | yes | 5      | yes  | yes      | **Ready**     |

Under `pragmatic` stance, all 8 issues remain visible. Two are flagged
Not Ready and will be **excluded from the auto-recommendation** but called
out below so you can override:

- **DEMO-1402** — needs acceptance criteria before pulling in. 8 pts is
  also a lot for a refactor with undefined "done" — recommend grooming
  before committing.
- **DEMO-1403** — needs story points. Backfill scope feels small but
  unestimated work distorts capacity math.

## Step 4 — Capacity Estimate

No `--capacity` override provided. Using 3-sprint rolling velocity from
the fixture:

| Sprint        | Completed Points |
| ------------- | ---------------- |
| DEMO Sprint 10 | 22               |
| DEMO Sprint 11 | 20               |
| DEMO Sprint 12 | 21               |
| **Average**   | **21.0**         |

3-sprint average velocity: **21 pts**. Recommended capacity (×0.85):
**~17.9 pts**. Rounding target to **18 pts** for selection.

> Note: demo app is a 4-person team using a t-shirt point scale. The
> P0 incident already eats 5 pts (~28% of capacity), so the rest of the
> sprint should be conservative.

## Step 5 — Sprint Recommendation

Selecting Ready issues in priority order until ~18 pts is reached.

```
Proposed DEMO Sprint 13 (target: 18 pts)

  DEMO-1400  P0  Bug    vendor-x callback signing key rotation broke prod   5 pts  Epic: DEMO-800
  DEMO-1401  P1  Story  Add alert for processor consumer lag > 5m           3 pts  Epic: DEMO-810
  DEMO-1404  P2  Story  Add tenant-scoped processor flag                    5 pts  Epic: DEMO-900
  DEMO-1407  P2  Story  Drop processor /v1 deprecated endpoints             5 pts  Epic: DEMO-900
  ────────────────────────────────────────────────────────────────────────────────
  Total: 18 pts  (100% of recommended capacity, 86% of avg velocity)
```

Grouped by epic for visibility:

- **Epic DEMO-800 (incident response):** DEMO-1400 — 5 pts
- **Epic DEMO-810 (observability):** DEMO-1401 — 3 pts
- **Epic DEMO-900 (processor modernization):** DEMO-1404, DEMO-1407 — 10 pts

### Rationale

- **P0 first, no exception.** DEMO-1400 is a production-impacting bug
  on the vendor-x signing key rotation. It anchors the sprint at 5 pts
  and is owned by alice, who is Ready.
- **P1 alerting next.** DEMO-1401 (consumer-lag alert) is small,
  observability-adjacent to the incident, and assigned to a different
  engineer (bob) so it parallelizes cleanly with the P0 fire.
- **Two P2 stories to fill.** DEMO-1404 (tenant-scoped flag, alice) and
  DEMO-1407 (drop /v1 endpoints, dave) are both Ready, both 5 pts, and
  both in the DEMO-900 modernization epic — pulling them together
  preserves epic focus.
- **DEMO-1402 deliberately skipped** despite being the next P2 in
  priority order. It's Not Ready (no AC) and 8 pts — too large and too
  ambiguous to commit to without grooming. Flagged for the next groom
  pass.
- **DEMO-1403 deliberately skipped** — Not Ready (no points). Easy fix;
  if dave estimates it during planning, it could swap in for one of the
  P3s if you choose to lower a P2.
- **P3s held back.** DEMO-1405 (2 pts docs) and DEMO-1406 (3 pts audit
  cleanup) are Ready but lower-priority than every P2. Held in reserve
  as stretch / swap candidates if a P2 is dropped.

### Risks / call-outs

- **WIP per engineer:** alice is now on DEMO-1400 (P0, 5 pts) **and**
  DEMO-1404 (5 pts). That's 10 pts on one person while the P0 is active —
  consider reassigning DEMO-1404 if the incident slips.
- **Epic concentration:** 10 of 18 pts (56%) sit in DEMO-900. Reasonable
  for a modernization quarter, but worth confirming with the PO that
  the incident epic (DEMO-800) doesn't need a second supporting issue.
- **Stretch options if capacity opens up:** DEMO-1405 (2 pts) →
  DEMO-1406 (3 pts), in that order. Adding both would push to 23 pts
  (109% of avg velocity) — not recommended.

---

## Step 6 — Confirm and Adjust

Does this sprint plan look right?

- Looks good — add these 4 issues to DEMO Sprint 13 (18 pts)
- Remove an issue (which one?)
- Add an issue from backlog — likely candidates: DEMO-1405 (2 pts),
  DEMO-1406 (3 pts), or override DEMO-1402 / DEMO-1403 (Not Ready)
- Change capacity and re-plan

_Awaiting confirmation — no Jira writes have been made._
