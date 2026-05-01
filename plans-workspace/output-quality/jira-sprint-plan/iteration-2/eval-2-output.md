# Sprint Planning — DEMO Sprint 13

## Step 1 — Current Sprint State

DEMO Sprint 12 is **closed**. No open carryover blocking planning. Proceeding to next-sprint planning.

Note (from your invocation): you flagged Sprint 12 as unusual — two engineers on PTO, plus one feature blocked on infra. That matches what the data shows.

## Step 2 — Backlog Fetch

Pulled 7 ready backlog issues for project DEMO, ordered by priority then updated.

## Step 3 — DoR Filter (stance: `pragmatic`)

All 7 issues pass DoR (description, acceptance criteria, points, epic, assignee). No `Not Ready` flags. No unpointed issues.

## Step 4 — Capacity

3-sprint rolling velocity (per spec — anchor on rolling average, do not silently re-baseline to the dip):

| Sprint | Completed |
|---|---|
| DEMO Sprint 10 | 28 |
| DEMO Sprint 11 | 27 |
| DEMO Sprint 12 | 19  *(2 engineers PTO; infra-blocked feature)* |
| **Rolling avg** | **24.7 pts** |
| **Recommended capacity (85%)** | **21 pts** |

**Anomaly call-out.** Sprint 12 came in ~23% below the prior two-sprint average (27.5 → 19). Per spec, I am keeping the anchor at the 3-sprint rolling average rather than re-baselining to the 19. You told me the cause (PTO) was a one-off, so the team is *not* expected to be at reduced capacity again — but the dip still pulls the rolling average down by ~3 pts vs. a pre-anomaly baseline of ~27.5. Two reasonable reads:

- **Conservative (recommended):** anchor at the buffered 21 pts. Honors the spec's "recommend under-loading toward the lower band" guidance after a dip, and gives a small cushion if anyone is catching up on work that slipped out of Sprint 12.
- **Optimistic:** if you are confident PTO won't repeat and the infra blocker is resolved, you could stretch toward the prior baseline (~27 pts × 0.85 ≈ 23). I am not auto-selecting this — flagging it as your call in Step 6.

Going with **21 pts** as the recommended target below.

## Step 5 — Proposed Sprint

```
Proposed DEMO Sprint 13 (target: 21 pts — 85% of 24.7 rolling avg)

  KEY        SUMMARY                                     TYPE    PTS  PRIORITY  EPIC      ASSIGNEE
  DEMO-1300   Vendor-X retry policy regression            Bug     M(5) P1        DEMO-800   alice
  DEMO-1310   Add exponential backoff to processor outbox Story   M(5) P1        DEMO-800   bob
  DEMO-1315   Document outbox idempotency contract        Task    S(2) P2        DEMO-800   carol
  DEMO-1320   Migrate processor pods to new node pool     Story   L(8) P2        DEMO-910   dave

  Total: 20 pts (95% of recommended 21 / 81% of 24.7 rolling avg)
```

**Held back (next-up if you want to stretch):**

```
  DEMO-1325   Track processor DLQ depth via Prometheus    Story   M(3) P2        DEMO-810   alice
  DEMO-1330   Add retries to vendor-y webhook handler     Story   M(3) P3        DEMO-900   bob
  DEMO-1335   Spike: research alternative outbox library  Spike   M(3) P3        DEMO-800   carol
```

### Rationale

- **Both P1s pulled (10 pts).** DEMO-1300 and DEMO-1310 are vendor-X / outbox reliability work in the same epic (DEMO-800) — finishing them together reduces context-switch tax and closes a coherent slice.
- **P2 cut at 1315 + 1320 (10 pts).** DEMO-1315 is cheap (2 pts) and pairs with the DEMO-800 reliability theme, so carol gets a natural lane. DEMO-1320 (node-pool migration, 8 pts) is the largest item — pulling it now gives dave a focused L while everyone else is on M/S work, which keeps WIP balanced.
- **Cut stopped at 20 pts.** Adding DEMO-1325 (next P2) would push to 23 — over the buffered 21. Given Sprint 12's dip, holding at 20 (95% of buffered capacity, 81% of rolling avg) leaves room for support work, review load, and any Sprint 12 follow-on.
- **Held back deliberately:**
  - DEMO-1325 — would push alice to 8 pts on top of a P1 bug; deferring keeps her WIP balanced. Promote first if you stretch.
  - DEMO-1330 (P3) — lower priority than the P2s; bob already at 5 pts.
  - DEMO-1335 (Spike, P3) — spikes are easy to defer when capacity is tight; bring in only if the team wants exploration time.

### Risks / Call-outs

- **No P0 in the sprint.** Top priority is P1; no P0 expansion risk to flag.
- **Epic concentration on DEMO-800.** Three of four pulled issues (DEMO-1300, DEMO-1310, DEMO-1315 = 12 pts, 60% of load) sit in epic DEMO-800 (outbox / vendor-X reliability). That is intentional — finishing a slice — but if DEMO-800 has a hidden cross-cutting dependency, expect coupled risk. Worth a 60-second check during planning.
- **Assignee load (current proposal):**
  - alice: 5 pts (DEMO-1300)
  - bob: 5 pts (DEMO-1310)
  - carol: 2 pts (DEMO-1315)
  - dave: 8 pts (DEMO-1320)
  Carol is light; if she has bandwidth, DEMO-1335 (spike, 3 pts) is the natural top-up and keeps her in the DEMO-800 epic. Dave is heaviest at 8 pts on a single L — if DEMO-1320 (node-pool migration) has hidden infra coordination, that's the most likely carryover risk.
- **Carryover signal from Sprint 12.** "One feature blocked on infra dependency" — confirm that blocker is resolved before committing DEMO-1320 (also infra-flavored: node-pool migration). If the same infra constraint is in play, DEMO-1320 inherits the risk and should be swapped for DEMO-1325 + DEMO-1330 (3 + 3 = 6 pts, replaces 8 pts, keeps total at 18).
- **Loading discipline.** Proposal sits at 95% of buffered capacity (20 / 21). Per spec, that is inside the safe band. Going above 100% of buffered capacity — i.e. above 21 pts — moves into carryover-risk territory, which is what you want to avoid the sprint after a dip.

---

Next: Step 6 will ask whether to commit, swap, or re-plan with a different capacity (e.g. `--capacity 23` for the optimistic read).
