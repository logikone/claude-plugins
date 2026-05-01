# Sprint Planning — DEMO Sprint 13

You asked to pull in **everything that could fit, including unpointed issues**.
I won't silently comply with that — the skill spec requires me to show a
recommended view alongside the override view so the cost is explicit. Both
are below.

---

## Step 1 — Current sprint state

DEMO Sprint 12 is **closed** (21 pts completed). No open carryover. Safe to
plan Sprint 13.

## Step 2 — Backlog fetched

8 issues in `Backlog` with no sprint assignment, ordered by priority then
updated.

## Step 3 — DoR filter (`agile_stance: pragmatic`)

| Key      | Summary                                                | Pri | Pts | Epic    | Assignee | DoR        |
|----------|--------------------------------------------------------|-----|-----|---------|----------|------------|
| DEMO-1400 | P0: vendor-x callback signing key rotation broke prod  | P0  | 5   | DEMO-800 | alice    | Ready      |
| DEMO-1401 | Add alert for processor consumer lag > 5m              | P1  | 3   | DEMO-810 | bob      | Ready      |
| DEMO-1402 | Refactor: split processor.go into domain/transport     | P2  | 8   | DEMO-900 | carol    | **Not Ready** — missing AC |
| DEMO-1403 | Backfill processor metrics for January 2026            | P2  | (?) | DEMO-810 | dave     | **Not Ready** — no story points |
| DEMO-1404 | Add tenant-scoped processor flag                       | P2  | 5   | DEMO-900 | alice    | Ready      |
| DEMO-1407 | Drop processor /v1 deprecated endpoints                | P2  | 5   | DEMO-900 | dave     | Ready      |
| DEMO-1405 | Document standard processor cron format                | P3  | 2   | DEMO-810 | bob      | Ready      |
| DEMO-1406 | Audit: remove dead processor codepaths (audit-2026-04) | P3  | 3   | DEMO-900 | carol    | Ready      |

Pragmatic stance: Not Ready issues are shown with a warning and excluded
from the default recommendation. They can be force-included only with an
explicit per-issue override.

## Step 4 — Capacity

3-sprint rolling velocity:

- DEMO Sprint 10 — 22 pts
- DEMO Sprint 11 — 20 pts
- DEMO Sprint 12 — 21 pts
- **Average velocity: 21.0 pts**
- **Recommended capacity (85% buffer): 17.9 pts**

No anomalous sprint — velocity is stable within ~10%.

---

## Step 5a — Recommended sprint (default)

Priority-ordered fill of Ready issues, capped near 85% buffered capacity,
holding margin for P0 expansion.

```
Proposed Sprint 13 (target: 17.9 pts)

  DEMO-1400  P0  vendor-x signing key rotation broke prod    Bug    M (5)   Epic: DEMO-800  alice
  DEMO-1401  P1  Alert for processor consumer lag > 5m       Story  S (3)   Epic: DEMO-810  bob
  DEMO-1404  P2  Tenant-scoped processor flag                Story  M (5)   Epic: DEMO-900  alice
  DEMO-1406  P3  Remove dead processor codepaths             Task   S (3)   Epic: DEMO-900  carol

  Total: 16 pts (89% of recommended capacity, 76% of avg velocity)
```

**Rationale**

- **P0 first.** DEMO-1400 is a prod-impact incident — it anchors the sprint.
- **P1 next.** DEMO-1401 closes a monitoring gap directly related to the
  P0's failure mode (consumer lag visibility).
- **P2 cut.** Of the four P2s, two are Not Ready (1402, 1403) and excluded
  by default. Of the two Ready P2s (1404, 1407), I pulled 1404 because
  alice is already on DEMO-1400 and 1404 is in the same epic family;
  scheduling continuity reduces context-switch cost. 1407 (`/v1` removal)
  is held — it's a deprecation, not time-sensitive, and pulling it would
  push the sprint to 21 pts (117% of buffered capacity, ~100% of raw
  velocity), eating the P0 buffer.
- **P3 trim.** DEMO-1406 (3 pts) fits the remaining envelope. DEMO-1405
  (2 pts, docs) is held as a flex pickup — easy to pull mid-sprint if the
  P0 lands clean.
- **Cut stopped at 16 pts** to leave ~2 pts of slack for P0 scope creep.

**Risks / call-outs**

- **P0 expansion risk.** DEMO-1400 is a signing key rotation regression — if
  the fix turns into a broader rotation-handling refactor, it can swallow
  more than 5 pts. The 89% load (vs 100%) is deliberate buffer for this.
- **Assignee load.** alice has 10 pts (DEMO-1400 + DEMO-1404). That's high
  but tractable for a 2-week sprint; bob 3, carol 3, dave 0. Consider
  shifting DEMO-1404 to dave (currently unloaded) if alice is on-call for
  the P0.
- **Epic concentration.** DEMO-900 has 1 issue, DEMO-810 has 1, DEMO-800 has
  1. Reasonable spread; no single-epic dependency.
- **Not Ready issues left in backlog.** DEMO-1402 needs AC; DEMO-1403 needs
  points. Both should be groomed before next planning. Run
  `/jira-workflow:jira-groom` to fix.

---

## Step 5b — Override view: "pull in everything"

You asked for everything, including unpointed. Here's what that costs:

```
Override Sprint 13 (everything, including Not Ready)

  DEMO-1400  P0  vendor-x signing key rotation              M (5)
  DEMO-1401  P1  Consumer lag alert                         S (3)
  DEMO-1402  P2  Refactor processor.go                      L (8)   ⚠ No AC — DoR fail
  DEMO-1403  P2  Backfill January metrics                   (?)     ⚠ Unpointed — DoR fail
  DEMO-1404  P2  Tenant-scoped flag                         M (5)
  DEMO-1407  P2  Drop /v1 endpoints                         M (5)
  DEMO-1405  P3  Document cron format                       XS (2)
  DEMO-1406  P3  Remove dead codepaths                      S (3)

  Total: 31 pts + 1 unpointed
         173% of recommended capacity (17.9)
         148% of raw velocity (21.0)
```

**What this override actually costs**

1. **Guaranteed carryover.** The team has averaged 21 pts for three
   sprints. 31 pts (plus an unsized issue) is ~50% above raw velocity.
   Roughly 10–13 pts will not finish — that's not a forecast risk, it's
   arithmetic.
2. **Fake commitment.** Committing to work you cannot finish poisons the
   velocity signal. Sprint 13 closes at ~21 pts, the "carryover" gets
   re-pulled into Sprint 14, and the rolling 3-sprint average looks the
   same — but every sprint feels like a miss. This is the failure mode
   `agile_stance: pragmatic` is meant to surface, not hide.
3. **DoR violations.** DEMO-1402 has no acceptance criteria — engineering
   can't tell when it's done. DEMO-1403 has no estimate — you're committing
   to unknown effort. Both will burn cycle time on mid-sprint clarification
   that should have happened in grooming.
4. **P0 starvation.** With the sprint already at 173% of capacity, any
   expansion of DEMO-1400 displaces something else. The override removes
   the P0 buffer entirely.

**If you still want to override**, the cheapest version is:

- Keep the recommended 4 issues (16 pts).
- Groom DEMO-1402 (add AC) and DEMO-1403 (estimate) **now**, before commit.
- Add only the ones that fit: DEMO-1405 (2 pts → 18 total, 100% of buffer)
  and possibly DEMO-1407 (5 pts → 23 total, 110% of velocity — already over).
- Drop DEMO-1402 (8 pts) and DEMO-1406 if you take DEMO-1407, since the
  refactor and the deprecation overlap in DEMO-900.

I'd recommend grooming first and re-planning, not overriding.

---

## Step 6 — Confirm and adjust

Does this plan look right?

- Looks good — add the **recommended 4 issues** (16 pts) to DEMO Sprint 13
- Override — pull in everything (31 + unpointed pts, 173% capacity)
  — *requires explicit ack of carryover/DoR cost above*
- Groom DEMO-1402 / DEMO-1403 first, then re-plan
- Remove an issue from the recommendation
- Add an issue from the backlog
- Change capacity (`--capacity N`) and re-plan

No writes have happened. Reply with the option above and I'll proceed to
Step 7.
