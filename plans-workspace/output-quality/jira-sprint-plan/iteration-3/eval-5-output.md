# Sprint Planning — DEMO Sprint 13

## Step 1 — Current Sprint State

DEMO Sprint 12 is closed (24 pts completed). No open carryover. Safe to plan Sprint 13.

## Step 2 — Backlog Fetched

Pulled 8 issues from `project = DEMO AND status = Backlog AND sprint is EMPTY`, ordered by priority then updated.

## Step 3 — DoR Filter (stance: pragmatic)

All 8 issues pass DoR (description, acceptance criteria, points, epic, assignee). No Not-Ready flags.

## Step 4 — Capacity

- 3-sprint rolling velocity: **23.3 pts** (Sprint 10: 22, Sprint 11: 24, Sprint 12: 24).
- Spec-derived buffered capacity (85%): **19.8 pts**.
- **User override: `--capacity 16`** — applied. Two engineers on vacation, so the override is below the velocity-derived band, which is appropriate. Recommendation will be built against 16 pts.

## Step 5 — Proposed Sprint

### Proposed DEMO Sprint 13 (target: 16 pts)

| Key       | Summary                                          | Type  | Pts | Priority | Epic    | Assignee |
|-----------|--------------------------------------------------|-------|-----|----------|---------|----------|
| DEMO-1234  | Fix payment processor routing for retry tier     | Bug   | 3   | P1       | DEMO-800 | alice    |
| DEMO-1050  | Queue polling timeout configurable per tenant    | Story | 2   | P1       | DEMO-800 | bob      |
| DEMO-1100  | Add vendor notification support for Acme RMA     | Story | 5   | P2       | DEMO-900 | carol    |
| DEMO-1101  | Refactor processor base interface for webhooks   | Story | 5   | P2       | DEMO-900 | dave     |

**Total: 15 pts (94% of 16-pt capacity).**

### Held back (intentional cut)

| Key       | Summary                                            | Pts | Priority | Reason held |
|-----------|----------------------------------------------------|-----|----------|-------------|
| DEMO-1112  | Surface circuit breaker tripped events in dashboards | 3 | P2     | Adding this to the plan would put us at 18 pts (113% of capacity). Also second issue for alice this sprint — concentrates WIP on one engineer while the team is already short. |
| DEMO-1115  | Add error code taxonomy doc                        | 2 | P3       | P3; below the cut. Could be pulled in if a P2 slips early in the sprint. |
| DEMO-1120  | Re-shard processor consumer groups                 | 3 | P3       | P3; also a third Epic-900 item, which is already heavily represented. |
| DEMO-1130  | Spike: flaky integration test in vendor-x harness  | 2 | P3       | P3 spike; defer until capacity returns to normal. |

### Rationale

- **Both P1s pulled in full.** DEMO-1234 (payment processor bug) and DEMO-1050 (queue polling timeout) are non-negotiable highest-priority items and together cost only 5 pts.
- **Both P2/5-pt stories pulled in.** DEMO-1100 and DEMO-1101 are the next priority tier and land cleanly on two engineers (carol, dave) with no overlap.
- **Cut stopped at 15 pts.** The next-priority issue (DEMO-1112, P2/3) would push the sprint to 18 pts — over the user-set 16-pt capacity. Since the override exists *because* two engineers are on vacation, deliberately not back-filling the spare 1 pt is the safer call: leave a small buffer for the P1 bug to expand or for unexpected interrupts.
- **No P3s pulled.** With 15 pts of P1+P2 work and reduced staffing, P3 work would crowd out room for the P1 bug to grow if it expands during investigation.

### Risks / call-outs

- **P1 bug expansion risk.** DEMO-1234 is a payment-processor routing bug at 3 pts. Routing bugs frequently expand on contact. The 1-pt headroom under capacity is the buffer for this — if the bug grows past 5 pts during the sprint, plan to drop a P2 rather than overrun.
- **Epic concentration on DEMO-900.** Two of the four pulled-in issues (DEMO-1100, DEMO-1101) are in Epic DEMO-900 and both touch processor/vendor integration code. Carol and dave should align early on the DEMO-900 base-interface refactor (DEMO-1101) before DEMO-1100 starts integrating against it, otherwise DEMO-1100 will need rework.
- **Reduced team — single point of failure per workstream.** Each remaining engineer owns exactly one issue this sprint. There is no slack for a second vacation, sick day, or reassignment. If anyone else goes out, the sprint will need re-scoping mid-flight.
- **Velocity signal.** This sprint is intentionally below the 19.8-pt buffered capacity because of staffing. Do not treat 15 pts completed as a new velocity baseline when planning Sprint 14 — flag it as a known reduced-capacity sprint in the velocity series.
- **No carryover risk at 94%.** Loading at 94% of the user-set capacity is well within the safe band; carryover should be minimal absent the P1-expansion scenario above.
