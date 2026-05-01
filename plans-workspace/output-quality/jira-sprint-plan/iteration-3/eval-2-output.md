# Sprint Planning — DEMO Sprint 13

Team: **demo app** (4 engineers) · Stance: **pragmatic** · Scale: **t-shirt**

---

## Step 1 — Current Sprint State

DEMO Sprint 12 is **closed**. No open carryover to reconcile. Proceeding with planning for **DEMO Sprint 13**.

Note from the closed sprint: two engineers were on PTO mid-sprint and one feature was blocked on an infra dependency. This is the "unusual sprint" you flagged — it is reflected in the velocity numbers below.

---

## Step 2 — Backlog Fetch

7 backlog issues retrieved (status = Backlog, sprint = EMPTY), ordered by priority then recency:

| Key      | Summary                                       | Type  | Priority | Pts | Epic    | Assignee |
|----------|-----------------------------------------------|-------|----------|-----|---------|----------|
| DEMO-1300 | Vendor-X retry policy regression              | Bug   | P1       | 5   | DEMO-800 | alice    |
| DEMO-1310 | Add exponential backoff to processor outbox   | Story | P1       | 5   | DEMO-800 | bob      |
| DEMO-1315 | Document outbox idempotency contract          | Task  | P2       | 2   | DEMO-800 | carol    |
| DEMO-1320 | Migrate processor pods to new node pool       | Story | P2       | 8   | DEMO-910 | dave     |
| DEMO-1325 | Track processor DLQ depth via Prometheus      | Story | P2       | 3   | DEMO-810 | alice    |
| DEMO-1330 | Add retries to vendor-y webhook handler       | Story | P3       | 3   | DEMO-900 | bob      |
| DEMO-1335 | Spike: research alternative outbox library    | Spike | P3       | 3   | DEMO-800 | carol    |

---

## Step 3 — DoR Filter

All 7 issues have description, acceptance criteria, story points, epic link, and assignee. Every issue is **Ready**. Pragmatic stance applies — no exclusions, no warnings.

---

## Step 4 — Capacity Estimate

3-sprint rolling velocity (per spec — anchor on the 3-sprint average, do not silently re-baseline to the dip):

| Sprint        | Completed Pts |
|---------------|---------------|
| DEMO Sprint 10 | 28            |
| DEMO Sprint 11 | 27            |
| DEMO Sprint 12 | 19            |
| **Average**   | **24.7**      |

**Recommended capacity: 24.7 × 0.85 ≈ 21 pts.**

### Anomalous-sprint call-out

Sprint 12 came in at 19 pts vs. a Sprint 10–11 average of 27.5 — that is a **~31% dip**, well past the 20% deviation threshold. The cause you described (two engineers on PTO, one infra block) is **transient**, so I am keeping the 3-sprint anchor at 24.7 rather than re-baselining to 19. However:

- If the same headcount conditions persist into Sprint 13 (still PTO, infra dep still blocking), the realistic ceiling is closer to **17–19 pts**, not 21.
- Recommendation: **load toward the lower band of the buffered range — ~18–20 pts** — to absorb any residual disruption without committing to a number you'll have to carry over.

You asked specifically to "set capacity from historical velocity and recommend a load." Doing exactly that:

- **Capacity (velocity-derived, 85% buffer): 21 pts**
- **Recommended load this sprint: ~18–20 pts** (lower band, given last sprint's signal)

---

## Step 5 — Sprint Recommendation

### Proposed DEMO Sprint 13 (target: ~18–20 pts of 21 buffered capacity)

Selected in priority order, stopping in the lower band of buffered capacity:

| Key      | Summary                                       | Type  | Pri | Pts | Epic    | Assignee |
|----------|-----------------------------------------------|-------|-----|-----|---------|----------|
| DEMO-1300 | Vendor-X retry policy regression              | Bug   | P1  | 5   | DEMO-800 | alice    |
| DEMO-1310 | Add exponential backoff to processor outbox   | Story | P1  | 5   | DEMO-800 | bob      |
| DEMO-1315 | Document outbox idempotency contract          | Task  | P2  | 2   | DEMO-800 | carol    |
| DEMO-1325 | Track processor DLQ depth via Prometheus      | Story | P2  | 3   | DEMO-810 | alice    |
| DEMO-1330 | Add retries to vendor-y webhook handler       | Story | P3  | 3   | DEMO-900 | bob      |

**Total: 18 pts (86% of 21-pt buffered capacity, 73% of 24.7 raw avg velocity)**

#### Grouped by epic

- **DEMO-800 (processor outbox / vendor-X reliability):** DEMO-1300, DEMO-1310, DEMO-1315 — 12 pts
- **DEMO-810 (observability):** DEMO-1325 — 3 pts
- **DEMO-900 (vendor-Y):** DEMO-1330 — 3 pts

#### Grouped by assignee (load check)

- alice: DEMO-1300 (5) + DEMO-1325 (3) = **8 pts**
- bob: DEMO-1310 (5) + DEMO-1330 (3) = **8 pts**
- carol: DEMO-1315 (2) = **2 pts**
- dave: **0 pts**

### Rationale

- **P1 reliability work first.** DEMO-1300 (Vendor-X retry regression) and DEMO-1310 (outbox backoff) are both on the same epic (DEMO-800) and address a coherent reliability story. Pulling them together lets the work land as a unit rather than ship a partial fix.
- **DEMO-1315 included** because it's a 2-pt doc task on the same epic — small, naturally pairs with the P1 outbox work, low cost to drop if pressure builds.
- **DEMO-1325 included** because at 3 pts it improves observability on the same processor surface area we're already fixing — same mental model, same code paths.
- **DEMO-1330 added** to round out bob's load and give the team a vendor-Y win at low risk.
- **Cut at 18 pts**, not higher, because: (a) Sprint 12's dip signals possible residual disruption, (b) the next eligible item is DEMO-1320 at **8 pts**, which would push the load to 26 pts — well over buffered capacity and over the raw 3-sprint average.
- **Held back deliberately:**
  - **DEMO-1320 (8 pts, node pool migration)** — too big to fit under the lower-band target, and dave has no other work, which is itself a smell (see risks). This is the natural #1 candidate for Sprint 14, or to swap in if DEMO-1330 gets deferred.
  - **DEMO-1335 (spike, 3 pts)** — P3 research spike, lowest priority, deferrable. Carol already has DEMO-1315; loading her with a spike on top would either crowd out the doc task or under-utilize her depending on how the spike sizes out.

### Risks / Call-outs

1. **Velocity anomaly is the headline risk.** Anchoring on 24.7 assumes Sprint 12's dip was transient. If the PTO or infra block carries forward into Sprint 13, the real ceiling is ~17–19 pts and even 18 is tight. Confirm in planning: are the two PTO engineers back? Is the infra dependency unblocked? If either answer is "no," cut DEMO-1330 (3 pts) to land at 15.
2. **Dave is unloaded.** Zero points assigned. Two reads:
   - (a) He's the natural owner of DEMO-1320 (node pool migration, 8 pts) and we're holding it deliberately — fine, but talk to him in planning about what he picks up. Adding DEMO-1320 brings the sprint to 26 pts which exceeds buffered capacity and the historical average; only do that if you're confident Sprint 12's dip is fully behind us **and** he has no Sprint 12 carryover I'm not seeing.
   - (b) If DEMO-1320 is genuinely next-sprint, dave needs different work pulled forward — flag in planning.
3. **Epic concentration on DEMO-800.** 12 of 18 pts (67%) sit in a single epic. That's coherent (same reliability theme) but creates a single-epic failure mode: if DEMO-1300's regression turns out to be deeper than the 5-pt estimate, half the sprint is at risk. Mitigation: keep DEMO-1325 and DEMO-1330 (the off-epic work) genuinely independent so the sprint doesn't fully stall.
4. **Two P1 bugs/stories on the same epic, same area.** alice (DEMO-1300) and bob (DEMO-1310) are both in the outbox/vendor-X code. Coordinate to avoid merge churn — pair on the design call, sequence the merges.
5. **No P0s in the sprint.** Good — no expansion-risk hotspot. (Listed only because the spec calls for an explicit P0 check.)
6. **Carryover risk is low at 18 pts** (86% of buffered capacity). If you want to push to the upper band (20–21 pts) you'd swap DEMO-1330 for DEMO-1335 (same 3 pts) or add DEMO-1335 on top to land at 21 — both are defensible; neither is recommended given the Sprint 12 signal.

---

*This is a draft recommendation. Nothing has been written to Jira. Step 6 (confirm/adjust) and Step 7 (write to sprint) are next.*
