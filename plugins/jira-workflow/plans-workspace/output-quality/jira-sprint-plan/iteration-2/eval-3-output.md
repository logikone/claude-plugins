# Sprint Planning — DEMO Sprint 13

## Step 1 — Current Sprint State

DEMO Sprint 12 is **closed** (21 pts completed). No open carryover. Safe to plan
the next sprint.

## Step 2 — Backlog Fetched

8 issues pulled from `project = DEMO AND status = Backlog AND sprint is EMPTY`,
ordered by priority DESC, updated DESC.

## Step 3 — DoR Filter (stance: pragmatic)

| Key      | Priority | Pts  | DoR        | Gap                             |
|----------|----------|------|------------|---------------------------------|
| DEMO-1400 | P0       | 5    | Ready      | —                               |
| DEMO-1401 | P1       | 3    | Ready      | —                               |
| DEMO-1402 | P2       | 8    | Not Ready  | missing acceptance criteria     |
| DEMO-1403 | P2       | —    | Not Ready  | no story points                 |
| DEMO-1404 | P2       | 5    | Ready      | —                               |
| DEMO-1405 | P3       | 2    | Ready      | —                               |
| DEMO-1406 | P3       | 3    | Ready      | —                               |
| DEMO-1407 | P2       | 5    | Ready      | —                               |

Pragmatic stance: Not Ready issues are visible but excluded from the
recommendation by default. DEMO-1402 needs AC; DEMO-1403 needs an estimate.
Both are blockers I would not wave through silently.

## Step 4 — Capacity

3-sprint rolling velocity (DEMO Sprints 10, 11, 12): **21.0 pts**
(22 / 20 / 21 — tight, low variance, no anomaly).

Recommended capacity (85% buffer): **17.9 pts**.

No `--capacity` override supplied.

## Step 5 — Sprint Recommendation

### Proposed DEMO Sprint 13 (target: 17.9 pts)

| Key      | Summary                                                   | Type  | Pts | Priority | Epic     | Assignee |
|----------|-----------------------------------------------------------|-------|-----|----------|----------|----------|
| DEMO-1400 | P0: vendor-x callback signing key rotation broke prod processor | Bug   | 5   | P0       | DEMO-800  | alice    |
| DEMO-1401 | Add alert for processor consumer lag > 5m                 | Story | 3   | P1       | DEMO-810  | bob      |
| DEMO-1404 | Add tenant-scoped processor flag                          | Story | 5   | P2       | DEMO-900  | alice    |

**Total: 13 pts (73% of buffered capacity, 62% of avg velocity).**

Held as named stretch (pull only if DEMO-1400 lands clean by mid-sprint):

| Key      | Summary                                  | Pts | Priority | Assignee |
|----------|------------------------------------------|-----|----------|----------|
| DEMO-1407 | Drop processor /v1 deprecated endpoints  | 5   | P2       | dave     |
| DEMO-1405 | Document standard processor cron format  | 2   | P3       | bob      |

### Rationale

- **DEMO-1400 (P0) anchors the sprint.** A live prod processor incident takes
  the top slot regardless of capacity arithmetic. Pulled first.
- **DEMO-1401 (P1) pairs with the incident.** Adding consumer-lag alerting on
  the same processor surface area is the correct follow-on — the incident
  exposed the gap. Different assignee (bob) so it doesn't compete with alice's
  P0 work.
- **DEMO-1404 (P2) is the highest-priority Ready P2.** Tenant-scoped flag is a
  shippable, well-formed unit of work. Goes to alice as her post-incident
  follow-up.
- **Cut at 13 pts (under buffered 17.9) — deliberate.** A live P0 incident
  carries expansion risk: scope grows once the on-call engineer opens the box.
  Loading to 100% of buffered capacity with a P0 in flight is how sprints
  miss. Holding ~5 pts of headroom is the prudent move; DEMO-1407 is named as
  the pull-in candidate if DEMO-1400 closes early.
- **DEMO-1402 held — Not Ready.** P2, but missing acceptance criteria. Under
  pragmatic stance this is flagged, not pulled. Carol should add AC during
  grooming so it's eligible next sprint.
- **DEMO-1403 held — unpointed.** P2 task, no estimate. Per skill spec,
  unpointed work cannot be committed. Dave should size it.
- **P3s held by default.** DEMO-1405 and DEMO-1406 are Ready but lower
  priority than the held P2s; they're stretch-only.

### Risks / Call-outs

- **P0 expansion risk (high).** DEMO-1400 is a vendor-callback signing key
  failure in prod — root-cause work often surfaces additional fixes (key
  rotation runbook, replay logic, secondary signing path). Reserve the
  ~5 pt buffer for this; do not back-fill it on day 1.
- **Alice WIP concentration.** Alice owns both DEMO-1400 (P0, 5 pts) and
  DEMO-1404 (P2, 5 pts) — 10 of the 13 committed pts. If the P0 expands she
  cannot also carry the flag work. Two options: (a) re-assign DEMO-1404 to
  carol or dave, or (b) leave it on alice but treat DEMO-1404 as the first
  thing to drop if the P0 grows.
- **Carol idle on the recommended slate.** Carol has no committed work
  because her two queued items (DEMO-1402, DEMO-1406) are Not Ready and P3
  respectively. Either (a) get DEMO-1402 to Ready during planning so it can
  be pulled, or (b) commit her to DEMO-1406 (P3, 3 pts) and bring total to
  16 pts — still under buffered capacity.
- **Epic concentration is fine.** Three epics represented (DEMO-800,
  DEMO-810, DEMO-900). No single-epic pile-up.
- **Carryover risk if the stretch is pulled too early.** 13 + 5 + 2 = 20
  pts is at avg velocity (95%) and above buffered capacity (112%). Only
  pull stretch if the P0 has actually closed — not "looks close to closing".
