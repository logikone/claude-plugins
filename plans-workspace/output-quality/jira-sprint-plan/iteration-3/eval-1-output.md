# Sprint Planning — DEMO Sprint 13

Team: **demo app** (4 engineers) · Stance: **pragmatic** · Scale: **t-shirt**

---

## Step 1 — Current Sprint State

DEMO Sprint 12 is **closed** (24 pts completed). No open carryover. Safe to plan
the next sprint.

## Step 2 — Backlog Fetched

8 candidate issues from `project = DEMO AND status = Backlog AND sprint is EMPTY`,
ordered by priority then updated.

## Step 3 — DoR Filter (pragmatic stance)

All 8 backlog issues have description, acceptance criteria, story points, epic
link, and assignee. **DoR status: 8/8 Ready.** No warnings.

## Step 4 — Capacity

3-sprint rolling velocity:

| Sprint        | Completed |
|---------------|-----------|
| DEMO Sprint 10 | 22 pts    |
| DEMO Sprint 11 | 24 pts    |
| DEMO Sprint 12 | 24 pts    |
| **Average**   | **23.3 pts** |

Recommended capacity (85% buffer): **23.3 × 0.85 ≈ 19.8 pts**.

Velocity is stable across the trailing window (variance < 10%), so the buffered
number is a reliable anchor. No anomaly call-out needed.

## Step 5 — Recommended Sprint

### Proposed DEMO Sprint 13 (target: 19.8 pts)

| Key      | Summary                                              | Type   | Pts | Priority | Epic    | Assignee |
|----------|------------------------------------------------------|--------|-----|----------|---------|----------|
| DEMO-1234 | Fix payment processor routing for retry tier        | Bug    | 3   | P1       | DEMO-800 | alice    |
| DEMO-1050 | Queue polling timeout configurable per tenant       | Story  | 2   | P1       | DEMO-800 | bob      |
| DEMO-1100 | Add vendor notification support for Acme RMA        | Story  | 5   | P2       | DEMO-900 | carol    |
| DEMO-1101 | Refactor processor base interface to support webhooks | Story | 5   | P2       | DEMO-900 | dave     |
| DEMO-1112 | Surface circuit breaker tripped events in dashboards | Story | 3   | P2       | DEMO-810 | alice    |

**Total: 18 pts (91% of 19.8 pt buffered capacity, 77% of 23.3 pt avg velocity).**

### Rationale

- **P1 tier first (DEMO-1234, DEMO-1050 — 5 pts).** Both are payment-path
  reliability work tied to Epic DEMO-800. Pulled in their entirety; nothing
  P1 was deferred.
- **P2 tier, epic-balanced (DEMO-1100, DEMO-1101, DEMO-1112 — 13 pts).** Two
  DEMO-900 stories advance the webhook/notification arc together — DEMO-1101
  unblocks downstream webhook work, so pairing it with DEMO-1100 is
  intentional. DEMO-1112 keeps observability epic DEMO-810 moving and
  spreads load to alice's second slot (a 3-pt task, not a heavy second
  card).
- **Cut at 18 pts.** Adding the next P3 candidate (DEMO-1115, 2 pts) would
  land at 20 pts — just over the 19.8 buffered capacity. Held back rather
  than risk carryover, since the 85% buffer exists precisely to absorb
  unplanned interrupts. If P1 work lands early, DEMO-1115 is the obvious
  pull-in.
- **Held deliberately:**
  - **DEMO-1115** (P3, 2 pts) — first stretch candidate; pull in if capacity opens.
  - **DEMO-1120** (P3, 3 pts) — re-shard work on Epic DEMO-900; would over-concentrate
    that epic at 13 pts in one sprint.
  - **DEMO-1130** (P3, 2 pts, Spike) — flaky-test investigation; scope is open-ended,
    better as a stretch or a dedicated cleanup sprint item.

### Risks / Call-outs

- **Assignee load (watch):**
  - alice: 2 cards (DEMO-1234 + DEMO-1112) = **6 pts**
  - bob: 1 card = 2 pts
  - carol: 1 card = 5 pts
  - dave: 1 card = 5 pts
  Alice is the heaviest-loaded engineer and is on the P1 bug. If DEMO-1234 expands,
  DEMO-1112 is the natural deferral.
- **Epic concentration:** DEMO-900 holds 10 of 18 pts (56%). Acceptable here
  because the two stories are sequenced (DEMO-1101 unblocks future webhook
  work), but worth flagging — a single epic stall would idle two engineers.
- **P1 expansion risk:** DEMO-1234 is a payment-path bug. Bug scope can grow
  during investigation. The 1.8 pt gap under buffered capacity is the
  intended cushion; do not pre-commit it to a stretch goal at planning time.
- **No carryover risk at this load.** 91% of buffered capacity / 77% of raw
  average leaves headroom for interrupts without setting a fake commitment.
