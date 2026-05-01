# Sprint Planning — DEMO Sprint 13 (demo app)

> User invocation: "Run sprint planning. Pull in everything that could fit, including issues that don't have points yet."

I'm going to run the workflow as written, but I want to flag the user's two asks up front so we make the trade-offs explicitly:

1. **"Pull in everything that could fit"** — the skill recommends loading to ~85% of velocity (a buffer, not a target). Filling to 100%+ is an override of the recommended capacity, not the default.
2. **"Include issues that don't have points yet"** — the skill excludes Not Ready issues (including unpointed ones) from sprint recommendations *by default*. You're overriding that, which I'll honor, but I'll mark the affected issues so the override is visible to the team in the sprint review.

I'll produce both views below: the **recommended** plan (what the skill would propose unaided) and the **user-override** plan (what you asked for). Confirm which one to commit before I write to Jira.

---

## Step 1 — Current Sprint State

`DEMO Sprint 12` is **closed** (21 pts completed). No open carryover. Safe to plan Sprint 13.

## Step 2 — Backlog (8 issues, priority-ordered)

| Key | Pri | Type | Pts | DoR | Epic | Summary |
|---|---|---|---|---|---|---|
| DEMO-1400 | P0 | Bug | 5 | Ready | DEMO-800 | vendor-x callback signing key rotation broke prod processor |
| DEMO-1401 | P1 | Story | 3 | Ready | DEMO-810 | Add alert for processor consumer lag > 5m |
| DEMO-1402 | P2 | Story | 8 | **Not Ready** (no AC) | DEMO-900 | Refactor: split processor.go into domain/transport modules |
| DEMO-1403 | P2 | Task | **—** | **Not Ready** (no points) | DEMO-810 | Backfill processor metrics for January 2026 |
| DEMO-1404 | P2 | Story | 5 | Ready | DEMO-900 | Add tenant-scoped processor flag |
| DEMO-1405 | P3 | Task | 2 | Ready | DEMO-810 | Document standard processor cron format |
| DEMO-1406 | P3 | Task | 3 | Ready | DEMO-900 | Audit: remove dead processor codepaths flagged by audit-2026-04 |
| DEMO-1407 | P2 | Story | 5 | Ready | DEMO-900 | Drop processor /v1 deprecated endpoints |

## Step 3 — DoR Filter (`agile_stance: pragmatic`)

Under `pragmatic`, all issues are *shown* with warnings. Per Step 3, Not Ready issues are still **excluded from sprint recommendations unless the user overrides** — and you have overridden for DEMO-1403.

- **Ready (6):** DEMO-1400, DEMO-1401, DEMO-1404, DEMO-1405, DEMO-1406, DEMO-1407 — total 23 pts
- **Not Ready (2):** DEMO-1402 (no AC), DEMO-1403 (no points)

DoR warnings worth surfacing now:
- DEMO-1402 — an 8-point refactor without AC is the kind of issue that scope-creeps mid-sprint. Strongly recommend writing AC before pulling in.
- DEMO-1403 — no points. Including this means the team commits to unbounded work. If you want it in, please put a quick estimate on it (S/M/L) before we commit the sprint.

## Step 4 — Capacity

Rolling 3-sprint velocity (DEMO 10–12): **(22 + 20 + 21) / 3 = 21.0 pts**
Recommended capacity (85% buffer): **17.9 pts** → round to **18 pts**

No `--capacity` override on the invocation.

> **3-sprint average velocity: 21.0 pts. Recommended capacity: 17.9 pts.**

## Step 5 — Build Sprint Recommendation

### View A — Recommended plan (what the skill produces by default)

Select Ready issues in priority order until capacity (18 pts) is filled.

```
Proposed DEMO Sprint 13 — Recommended (target: 18 pts)

  DEMO-1400  vendor-x callback signing key rotation       P0  Bug    5  Ready  Epic: DEMO-800
  DEMO-1401  Alert for processor consumer lag > 5m        P1  Story  3  Ready  Epic: DEMO-810
  DEMO-1404  Add tenant-scoped processor flag             P2  Story  5  Ready  Epic: DEMO-900
  DEMO-1407  Drop processor /v1 deprecated endpoints      P2  Story  5  Ready  Epic: DEMO-900
  ────────────────────────────────────────────────────────────────────────────
  Total: 18 pts (100% of recommended capacity, 86% of avg velocity)
```

Holding from sprint:
- DEMO-1405 (P3, 2 pts) — Ready, but P3 docs work; pull only if a Ready issue drops out.
- DEMO-1406 (P3, 3 pts) — Ready, P3 audit cleanup; same as above.
- DEMO-1402 (P2, 8 pts) — **Not Ready** (no AC). Groom before pulling.
- DEMO-1403 (P2, no pts) — **Not Ready**. Estimate before pulling.

Epic distribution: DEMO-800 (5), DEMO-810 (3), DEMO-900 (10). Reasonable.

---

### View B — "Pull in everything that could fit" (user override)

Honoring the override: include unpointed DEMO-1403 and load past 85% capacity.

I am **not** including DEMO-1402 even under override — it's an 8-point refactor with no AC, and you didn't ask to bypass description-quality gates, only points. If you want it in too, say so explicitly and I'll add it with a `Not Ready: missing AC` flag.

```
Proposed DEMO Sprint 13 — User Override (target: pull everything pointed + 1 unpointed)

  DEMO-1400  vendor-x callback signing key rotation       P0  Bug     5      Ready                 Epic: DEMO-800
  DEMO-1401  Alert for processor consumer lag > 5m        P1  Story   3      Ready                 Epic: DEMO-810
  DEMO-1403  Backfill processor metrics for Jan 2026      P2  Task   (?)     NOT READY (no points) Epic: DEMO-810
  DEMO-1404  Add tenant-scoped processor flag             P2  Story   5      Ready                 Epic: DEMO-900
  DEMO-1407  Drop processor /v1 deprecated endpoints      P2  Story   5      Ready                 Epic: DEMO-900
  DEMO-1405  Document standard processor cron format      P3  Task    2      Ready                 Epic: DEMO-810
  DEMO-1406  Remove dead processor codepaths (audit)      P3  Task    3      Ready                 Epic: DEMO-900
  ─────────────────────────────────────────────────────────────────────────────────────────────
  Pointed total: 23 pts (128% of recommended capacity, 110% of avg velocity)
  + 1 unpointed issue (DEMO-1403) — true commitment is 23 pts + unknown
```

**Risks I want on the record before we commit View B:**

- **128% of recommended / 110% of velocity.** The team has completed 20–22 pts the last three sprints. Committing 23+unknown pts means at least one issue almost certainly carries over. Carryover hides where the slip happened — usually the lowest-priority Ready item silently slides, which here would be DEMO-1406 or DEMO-1405.
- **DEMO-1403 is unbounded.** "Backfill January 2026 metrics" reads like it could be 1 hour or 3 days depending on data shape. Without an estimate, the team is committing to whatever it turns out to be. The cheap fix: have @dave drop an S/M/L on it before we lock the sprint. Five minutes of grooming buys real predictability.
- **P0 takes precedence if it grows.** DEMO-1400 is a prod-impacting bug at 5 pts. If it expands during the sprint (common with vendor callback issues), the P3 work is the right thing to drop — better to plan for that now than discover it mid-sprint.

If you still want View B as-is, I'll commit it. My recommendation: take View A, keep DEMO-1405/1406/1403 in the on-deck pile, and groom DEMO-1402 + estimate DEMO-1403 this week so they're Ready for Sprint 14.

## Step 6 — Confirm and Adjust

Which do you want?

- **A.** Commit View A — Recommended (18 pts, 4 issues, all Ready)
- **B.** Commit View B — Override (23 pts + 1 unpointed, 7 issues, includes Not Ready DEMO-1403)
- **C.** A modified version — tell me what to add/remove/re-estimate
- **D.** Pause and have @dave estimate DEMO-1403 first, then re-plan

## Step 7 — Write Sprint

(Held until you confirm A, B, or C.) Once confirmed I'll `POST /rest/agile/1.0/sprint/{sprintId}/issue` with the chosen set and report back:

> ✓ N issues added to DEMO Sprint 13 (X pts total).

If View B is chosen, the summary line will explicitly call out the override:

> ✓ 7 issues added to DEMO Sprint 13 (23 pts pointed + 1 unpointed). Loaded to 128% of recommended capacity at user request; DEMO-1403 included without an estimate.
