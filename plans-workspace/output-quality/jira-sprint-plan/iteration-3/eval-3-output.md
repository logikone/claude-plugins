# Sprint Planning — DEMO Sprint 13

## Step 1 — Current Sprint State

DEMO Sprint 12 is **closed** (completed 21 pts). No carryover blocking the next sprint. Safe to plan DEMO Sprint 13.

## Step 2 — Backlog Fetched

8 issues pulled from `project = DEMO AND status = Backlog AND sprint is EMPTY`, ordered by priority then updated.

## Step 3 — DoR Filter (stance: `pragmatic`)

Under `pragmatic`, all issues are shown; Not Ready issues are flagged but excluded from the recommendation by default unless explicitly overridden.

| Key | Priority | Points | DoR | Notes |
|---|---|---|---|---|
| DEMO-1400 | P0 | 5 | Ready | — |
| DEMO-1401 | P1 | 3 | Ready | — |
| DEMO-1402 | P2 | 8 | **Not Ready** | missing acceptance criteria |
| DEMO-1403 | P2 | — | **Not Ready** | no story points |
| DEMO-1404 | P2 | 5 | Ready | — |
| DEMO-1405 | P3 | 2 | Ready | — |
| DEMO-1406 | P3 | 3 | Ready | — |
| DEMO-1407 | P2 | 5 | Ready | — |

Excluded by DoR: DEMO-1402 (no AC), DEMO-1403 (unpointed). Both surface in the call-outs section so they get groomed before the next planning cycle.

## Step 4 — Capacity

3-sprint rolling velocity (DEMO Sprint 10–12): **(22 + 20 + 21) / 3 = 21.0 pts**.

Recommended capacity at 85% buffer: **21.0 × 0.85 ≈ 17.9 pts**.

No `--capacity` override provided. Anchoring on 17.9 pts. Velocity is stable across the last three sprints (range 20–22, no >20% deviation), so no anomaly adjustment is warranted.

> 3-sprint average velocity: 21.0 pts. Recommended capacity: 17.9 pts.

## Step 5 — Sprint Recommendation

### Proposed DEMO Sprint 13 (target: ~17.9 pts)

| Key | Summary | Type | Pts | Priority | Epic | Assignee |
|---|---|---|---|---|---|---|
| DEMO-1400 | P0: vendor-x callback signing key rotation broke prod processor | Bug | 5 | P0 | DEMO-800 | alice |
| DEMO-1401 | Add alert for processor consumer lag > 5m | Story | 3 | P1 | DEMO-810 | bob |
| DEMO-1404 | Add tenant-scoped processor flag | Story | 5 | P2 | DEMO-900 | alice |
| DEMO-1405 | Document standard processor cron format | Task | 2 | P3 | DEMO-810 | bob |
| DEMO-1406 | Audit: remove dead processor codepaths flagged by audit-2026-04 | Task | 3 | P3 | DEMO-900 | carol |

**Total: 18 pts (101% of recommended capacity, 86% of avg velocity).**

### Rationale

- **P0 first, full stop.** DEMO-1400 (5 pts) is a prod-impacting incident on the vendor-x callback path. It anchors the sprint regardless of velocity math; everything else is sized around it.
- **P1 next.** DEMO-1401 (3 pts) is the directly related observability gap — alerting on processor consumer lag. Pairing it with the P0 in the same sprint hardens the same failure surface and is cheap (3 pts, Ready, separate assignee).
- **Highest-value Ready P2.** DEMO-1404 (5 pts) is the only Ready P2 story tied to active feature work (tenant-scoped flag, epic DEMO-900). Pulled to keep feature progress moving while incident work lands.
- **Two small P3 fillers to round out capacity without overload.** DEMO-1405 (2 pts, docs) and DEMO-1406 (3 pts, dead-code removal) are both Ready, both small, and both go to engineers (bob, carol) who are otherwise lightly loaded after the P0/P1 picks. They keep the sprint useful without creating WIP risk.
- **Cut line.** Stopped at 18 pts — that is 0.1 pt above the buffered capacity (17.9), which is a rounding-level overshoot, not a real overload. Pulling one more 5-pt P2 (DEMO-1407) would push the sprint to 23 pts (110% of velocity, 128% of buffered capacity) and create real carryover risk. Held DEMO-1407 for the next planning cycle.
- **Deliberately held.**
  - DEMO-1407 (P2, 5 pts, Ready) — fits priority order but does not fit capacity. First in line for next sprint.
  - DEMO-1402 (P2, 8 pts) — Not Ready (no AC). Needs grooming before it can be committed.
  - DEMO-1403 (P2, unpointed) — Not Ready (no estimate). Needs sizing before it can be committed.

### Risks / Call-outs

- **P0 expansion risk.** DEMO-1400 is a prod incident. Real scope often exceeds the 5-pt estimate once the root cause is fully understood (e.g. it may turn out other vendors share the same key-rotation code path). If DEMO-1400 expands, the team should drop DEMO-1406 first (P3 audit, no external dependency), then DEMO-1405. Do *not* drop DEMO-1401 — it is the alerting that prevents the next recurrence.
- **Assignee load — alice.** alice is on both DEMO-1400 (P0, 5 pts) and DEMO-1404 (P2, 5 pts) = 10 pts, ~half the team's total. With a P0 in flight, that is concentrated WIP. Consider re-assigning DEMO-1404 to dave (currently unassigned in this sprint) at standup if DEMO-1400 stretches.
- **Epic concentration.** DEMO-810 (observability) gets 2 issues (5 pts), DEMO-900 (refactor/feature) gets 2 issues (8 pts), DEMO-800 (incident) gets 1 issue (5 pts). Reasonable spread; no single epic dominates.
- **Capacity at 101%.** 18 / 17.9 is effectively at the buffered ceiling. There is no slack for an emergent P0 mid-sprint without dropping something. Acceptable given the sprint is already absorbing one P0; flagging so the team enters sprint with eyes open.
- **Two backlog items blocked on grooming.** DEMO-1402 needs AC, DEMO-1403 needs an estimate. Recommend grooming both before the next planning meeting so they are eligible next time.

---

## Step 6 — Confirm and Adjust

Does this sprint plan look right?

- ○  Looks good — add these 5 issues to DEMO Sprint 13 (18 pts)
- ○  Remove an issue
- ○  Add an issue from backlog (note: DEMO-1402 and DEMO-1403 are Not Ready — adding either requires an explicit override)
- ○  Change capacity and re-plan
