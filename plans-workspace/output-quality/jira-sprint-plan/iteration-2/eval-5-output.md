# Sprint Planning — DEMO Sprint 13

## Step 1 — Current Sprint State

DEMO Sprint 12 is **closed** (24 pts completed). No carryover. Clear to plan DEMO Sprint 13.

## Step 2 — Backlog Fetched

Pulled 8 unscheduled `Backlog` issues from project DEMO, ordered by priority then last-updated.

## Step 3 — DoR Filter (`agile_stance: pragmatic`)

All 8 backlog issues have description, acceptance criteria, story points, epic link, and assignee. **All Ready.** No DoR warnings to surface.

## Step 4 — Capacity

- 3-sprint rolling velocity (Sprints 10–12): **23.3 pts**
- Buffered recommendation (×0.85): **19.8 pts**
- **User override:** `--capacity 16` (two engineers on vacation)

Anchoring on 16 pts for this sprint. Treating the override as authoritative — historical velocity is shown only for context, not used as the target.

## Step 5 — Proposed Sprint

```
Proposed DEMO Sprint 13 (target: 16 pts — user override)

  KEY        SUMMARY                                                  TYPE    PTS  PRIORITY  EPIC      ASSIGNEE
  DEMO-1234   Fix payment processor routing for retry tier             Bug     3    P1        DEMO-800   alice
  DEMO-1050   Queue polling timeout configurable per tenant            Story   2    P1        DEMO-800   bob
  DEMO-1100   Add vendor notification support for Acme RMA             Story   5    P2        DEMO-900   carol
  DEMO-1101   Refactor processor base interface to support webhooks    Story   5    P2        DEMO-900   dave

  Total: 15 pts (94% of 16-pt capacity)
```

**Grouped by epic**

- **DEMO-800 (Reliability):** DEMO-1234, DEMO-1050 — 5 pts
- **DEMO-900 (Vendor / RMA platform):** DEMO-1100, DEMO-1101 — 10 pts

**Held back (deliberately not pulled):**

- DEMO-1112 (P2, 3 pts, alice) — pulling would push to 18 pts (113% of override). Held.
- DEMO-1115 (P3, 2 pts, bob) — would push to 17 pts (106%). Held.
- DEMO-1120 (P3, 3 pts, carol) — would push to 18 pts. Held.
- DEMO-1130 (P3, 2 pts, dave) — would push to 17 pts. Held.

### Rationale

- **Both P1s pulled first** (DEMO-1234, DEMO-1050, 5 pts on epic DEMO-800). Reliability work for the retry/timeout path is the highest-priority load and is intentionally absorbed before any P2.
- **Two P2s next** (DEMO-1100, DEMO-1101, 10 pts on epic DEMO-900). Strict priority order; both are Ready and assigned. They land 15 pts.
- **Cut at 15 pts (94%).** The next eligible item by priority is DEMO-1112 (P2, 3 pts), which would put the sprint at 18 pts — 13% over the user's stated capacity. With two engineers out, deliberately under-loading by 1 pt is the right call rather than swapping a higher-priority item for a smaller lower-priority one (which would be priority inversion).
- **No unpointed work** — every selected issue carries a t-shirt point estimate, no `(?)` flags.

### Risks / Call-outs

- **Capacity is reduced by ~19% vs. buffered velocity (16 vs. 19.8).** This sprint should be treated as a calibration data point, not a velocity signal. Do not roll it into the rolling average without flagging the PTO context.
- **Epic concentration on DEMO-900 (vendor / RMA, 10 of 15 pts, 67%).** DEMO-1100 and DEMO-1101 both touch the processor / vendor surface; if the refactor (DEMO-1101) lands first, DEMO-1100 may need re-baselining. Recommend dave starts DEMO-1101 early so carol can rebase DEMO-1100 onto the new interface mid-sprint.
- **WIP per assignee (assuming alice and bob are the absent engineers, OR carol and dave — confirm before commit):**
  - alice: DEMO-1234 (3 pts)
  - bob: DEMO-1050 (2 pts)
  - carol: DEMO-1100 (5 pts)
  - dave: DEMO-1101 (5 pts)
  - **Important:** the plan currently distributes work across all four engineers. If two of them are actually on vacation, this sprint is materially over-allocated to the absent engineers and the plan needs to be re-balanced onto the two available engineers before commit. Please confirm who is out and re-plan accordingly — a 16-pt capacity for two engineers means ~8 pts/engineer, not 4×4.
- **No P0s in plan** — no P0 expansion risk this sprint.
- **No carryover risk at 94% load** — buffered cleanly under the override.
- **Headroom (1 pt) is intentional** and gives slack for the retry-tier bug (DEMO-1234) if it expands during investigation.

## Step 6 — Confirm and Adjust

Does this sprint plan look right?

- ○ Looks good — add these 4 issues to DEMO Sprint 13
- ○ Re-balance assignees first (tell me who is on vacation so I can reassign or hold work)
- ○ Remove an issue
- ○ Add an issue from backlog (note: anything added pushes over the 16-pt override)
- ○ Change capacity and re-plan

**Strong recommendation:** before confirming, name the two engineers on vacation so the assignee distribution can be corrected. Committing as-is will create fake commitments on absent engineers' work — exactly the carryover failure mode the capacity override was meant to avoid.
