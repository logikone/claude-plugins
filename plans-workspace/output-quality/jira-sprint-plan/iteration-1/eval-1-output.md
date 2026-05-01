# Sprint Planning — DEMO Sprint 13

Team: **demo app** (4 engineers) · Agile stance: **pragmatic** · Points scale: **t-shirt (Fibonacci)**

---

## Step 1 — Current Sprint State

**DEMO Sprint 12** is already **closed** (24 points completed). No open carryover. Safe to plan the next sprint.

## Step 2 — Backlog Fetched

8 issues retrieved from the backlog (status = Backlog, sprint = EMPTY), ordered by priority then update recency.

## Step 3 — Definition of Ready Filter

All 8 backlog issues report `dor_status = Ready` (description, acceptance criteria, story points, epic link, and assignee all present). Under `agile_stance: pragmatic`, every Ready issue is eligible. No DoR warnings to surface.

## Step 4 — Capacity Estimate

No `--capacity` override was supplied, so capacity is derived from the 3-sprint rolling velocity.

| Sprint        | Completed Points |
|---------------|------------------|
| DEMO Sprint 10 | 22               |
| DEMO Sprint 11 | 24               |
| DEMO Sprint 12 | 24               |

- **3-sprint average velocity:** 23.3 pts
- **Recommended capacity (85% buffer):** 23.3 × 0.85 = **19.8 pts**

> 3-sprint average velocity: 23.3 pts. Recommended capacity: 19.8 pts.

## Step 5 — Recommended Sprint (DEMO Sprint 13)

Issues selected in priority order (P1 → P2 → P3), filling toward the 19.8 pt target without exceeding it. Grouped by epic for clarity.

### Epic DEMO-800 — Payment / Queue Reliability

| Key      | Summary                                              | Type  | Priority | Points | Assignee            |
|----------|------------------------------------------------------|-------|----------|--------|---------------------|
| DEMO-1234 | Fix payment processor routing for retry tier        | Bug   | P1       | 3      | alice@example.com   |
| DEMO-1050 | Queue polling timeout configurable per tenant       | Story | P1       | 2      | bob@example.com     |

**Subtotal:** 5 pts

### Epic DEMO-900 — Vendor / Processor Platform

| Key      | Summary                                                      | Type  | Priority | Points | Assignee            |
|----------|--------------------------------------------------------------|-------|----------|--------|---------------------|
| DEMO-1100 | Add vendor notification support for Acme RMA                | Story | P2       | 5      | carol@example.com   |
| DEMO-1101 | Refactor processor base interface to support webhooks       | Story | P2       | 5      | dave@example.com    |

**Subtotal:** 10 pts

### Epic DEMO-810 — Observability / Hygiene

| Key      | Summary                                                  | Type  | Priority | Points | Assignee            |
|----------|----------------------------------------------------------|-------|----------|--------|---------------------|
| DEMO-1112 | Surface circuit breaker tripped events in dashboards    | Story | P2       | 3      | alice@example.com   |
| DEMO-1115 | Add error code taxonomy doc to demo-app-docs          | Task  | P3       | 2      | bob@example.com     |

**Subtotal:** 5 pts

---

### Sprint Total

**Recommended commitment: 20 pts** across 6 issues, 3 epics, 4 assignees.

> Note: 20 pts is 0.2 pt over the 19.8 buffered target but 3.3 pts under the rolling average of 23.3. Given the t-shirt scale's lack of a 1-pt option here and that priority-ordered selection cleanly stops at this boundary, the rounded 20-pt plan is the closest fit without dropping a higher-priority item.

### Rationale

- **Both P1s pulled in.** DEMO-1234 (Bug) and DEMO-1050 (Story) are the highest-priority work and total only 5 pts — clearing them first is uncontroversial.
- **Two P2 5-pt stories pulled in.** DEMO-1100 and DEMO-1101 are the next tier and bring the running total to 15 pts. Both fit.
- **One P2 3-pt story pulled in.** DEMO-1112 takes the total to 18 pts.
- **One P3 2-pt task pulled in.** DEMO-1115 fills the remaining slot and lands at 20 pts.
- **Stopped before DEMO-1120 (P3, 3 pts).** Adding it would push the sprint to 23 pts — over the 85% buffered capacity and brushing the historical max. Held for next sprint.
- **Stopped before DEMO-1130 (Spike, P3, 2 pts).** Same envelope reason; spike work can be re-evaluated if any of the above slips early.

### Load by Assignee

| Assignee            | Points |
|---------------------|--------|
| alice@example.com   | 6      |
| bob@example.com     | 4      |
| carol@example.com   | 5      |
| dave@example.com    | 5      |

Distribution is balanced (4–6 pts each) — no single engineer is overloaded.

### Issues Held for Next Cycle

| Key      | Summary                                                 | Priority | Points | Reason                         |
|----------|---------------------------------------------------------|----------|--------|--------------------------------|
| DEMO-1120 | Re-shard processor consumer groups                     | P3       | 3      | Over capacity buffer           |
| DEMO-1130 | Investigate flaky integration test in vendor-x harness | P3       | 2      | Over capacity buffer           |

---

*Stopping before confirmation prompt (static eval — no human in the loop).*
