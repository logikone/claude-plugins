# Sprint Planning — DEMO Sprint 13

## Step 1 — Current Sprint State

DEMO Sprint 12 is **closed** (24 pts completed). No open carryover issues.
Safe to plan the next sprint.

## Step 2 — Backlog Fetched

Project: `DEMO` — pulled 8 candidate issues from the backlog (status =
Backlog, sprint is EMPTY), ordered by priority then recency.

| Key | Summary | Type | Priority | Pts | Epic | Assignee |
|---|---|---|---|---|---|---|
| DEMO-1234 | Fix payment processor routing for retry tier | Bug | P1 | 3 | DEMO-800 | alice |
| DEMO-1050 | Queue polling timeout configurable per tenant | Story | P1 | 2 | DEMO-800 | bob |
| DEMO-1100 | Add vendor notification support for Acme RMA | Story | P2 | 5 | DEMO-900 | carol |
| DEMO-1101 | Refactor processor base interface to support webhooks | Story | P2 | 5 | DEMO-900 | dave |
| DEMO-1112 | Surface circuit breaker tripped events in dashboards | Story | P2 | 3 | DEMO-810 | alice |
| DEMO-1115 | Add error code taxonomy doc to demo-app-docs | Task | P3 | 2 | DEMO-810 | bob |
| DEMO-1120 | Re-shard processor consumer groups | Story | P3 | 3 | DEMO-900 | carol |
| DEMO-1130 | Investigate flaky integration test in vendor-x harness | Spike | P3 | 2 | DEMO-810 | dave |

Backlog total: **25 pts**.

## Step 3 — DoR Filter (stance: pragmatic)

All 8 candidates have description, acceptance criteria, points, epic link,
and assignee. **DoR status: 8 / 8 Ready.** No issues flagged.

## Step 4 — Capacity

Historical velocity (last 3 closed sprints):

| Sprint | Completed |
|---|---|
| DEMO Sprint 10 | 22 |
| DEMO Sprint 11 | 24 |
| DEMO Sprint 12 | 24 |

- 3-sprint average velocity: **23.3 pts**
- Recommended capacity (85% buffer): **19.8 pts**

Velocity is stable (range 22–24, no >20% deviation), so the rolling
average is a clean anchor. No `--capacity` override supplied — using
19.8 pts.

## Step 5 — Sprint Recommendation

```
Proposed DEMO Sprint 13 (target: 19.8 pts)

  DEMO-1234  Fix payment processor routing for retry tier         Bug    P1  M (3)  Epic: DEMO-800  alice
  DEMO-1050  Queue polling timeout configurable per tenant        Story  P1  S (2)  Epic: DEMO-800  bob
  DEMO-1100  Add vendor notification support for Acme RMA         Story  P2  L (5)  Epic: DEMO-900  carol
  DEMO-1101  Refactor processor base interface to support webhooks Story P2  L (5)  Epic: DEMO-900  dave
  DEMO-1112  Surface circuit breaker tripped events in dashboards Story  P2  M (3)  Epic: DEMO-810  alice

  Total: 18 pts (91% of recommended capacity, 77% of avg velocity)
```

### Rationale

- **P1 tier (5 pts) — pulled in full.** Both P1s are small and unblock
  the payment-retry workstream under DEMO-800. Leaving either out would
  defer a Bug that is already prioritized above all other P2 work.
- **P2 tier (13 pts) — pulled in full.** The three P2 stories complete
  the next coherent slice: DEMO-1100 / DEMO-1101 advance the vendor-webhook
  refactor under DEMO-900; DEMO-1112 closes the observability gap on circuit
  breakers under DEMO-810. Cutting any of them would either (a) split an
  epic mid-sprint or (b) leave a teammate without committed work.
- **Cut line at 18 pts (91%).** Adding the smallest P3 (DEMO-1115 or
  DEMO-1130, 2 pts each) pushes the sprint to 20 pts — that's 101% of the
  19.8-pt buffered capacity, which defeats the buffer's purpose. The
  intent of the 85% buffer is to absorb interrupts, reviews, and unknowns
  without manufacturing carryover. Held back deliberately rather than
  over-committed.
- **Held for next sprint:** DEMO-1115 (P3 docs, 2), DEMO-1120 (P3 re-shard,
  3), DEMO-1130 (P3 spike, 2) — 7 pts of P3 work stays in the backlog as
  ready pull-in candidates if the team finishes early or if a P2 gets
  blocked.

### Risks / Call-outs

- **P1 in-sprint expansion risk.** DEMO-1234 is a P1 Bug on payment
  routing. If the root cause turns out to be deeper than the retry tier,
  scope can balloon mid-sprint. Recommend the assignee timebox a spike on
  day 1 and flag for re-scoping before pulling in any P3 filler.
- **Epic concentration on DEMO-900.** Two of five issues (10 of 18 pts,
  56% of the sprint) sit on DEMO-900 (vendor-webhook refactor) and both
  are L-sized. If DEMO-1101 (the base-interface refactor) slips, DEMO-1100
  is at risk because it builds on the same surface. Consider sequencing
  DEMO-1101 first or pairing dave + carol early in the sprint.
- **Assignee WIP balance.** Alice carries 2 issues / 6 pts (DEMO-1234 +
  DEMO-1112); bob 1 / 2; carol 1 / 5; dave 1 / 5. Alice is the only
  multi-issue assignee — manageable, but watch for WIP creep if DEMO-1234
  expands.
- **Carryover risk: low.** At 91% of buffered capacity (77% of raw avg
  velocity), the plan is conservatively under-loaded by design. No
  carryover risk unless the DEMO-1234 or DEMO-1101 expansion risks
  materialize.
- **No unpointed work.** All 5 issues are estimated; no `(?)` flags.
