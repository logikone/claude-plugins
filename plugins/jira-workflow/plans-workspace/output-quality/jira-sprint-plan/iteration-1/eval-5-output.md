# jira-sprint-plan — Simulated Run (eval-5)

**Fixture:** `base`
**User invocation:** `Plan the next sprint with --capacity 16 (lower than historical because two engineers are on vacation).`
**Resolved args:** `--capacity 16` (user override), `--sprint-name` not provided → use `next_sprint_name` from fixture (`DEMO Sprint 13`).

---

## Step 1 — Assess Current Sprint State

`DEMO Sprint 12` is **closed** (completed 24 pts). No active sprint, no open carry-over. Safe to plan `DEMO Sprint 13`.

## Step 2 — Fetch Backlog

Project: `DEMO` (from `.jira-workflow.json`, fixture team = demo app).

Would run:
```jql
project = DEMO AND status = Backlog AND sprint is EMPTY
ORDER BY priority DESC, updated DESC
```

Live call skipped — using fixture backlog (8 issues).

## Step 3 — DoR Filter

`agile_stance = pragmatic` (from fixture). All 8 issues have description, acceptance criteria, points, epic link, and assignee → **all Ready**. No Not-Ready warnings to surface.

| Key | Pri | Type | Pts | DoR |
|---|---|---|---|---|
| DEMO-1234 | P1 | Bug | 3 | Ready |
| DEMO-1050 | P1 | Story | 2 | Ready |
| DEMO-1100 | P2 | Story | 5 | Ready |
| DEMO-1101 | P2 | Story | 5 | Ready |
| DEMO-1112 | P2 | Story | 3 | Ready |
| DEMO-1115 | P3 | Task | 2 | Ready |
| DEMO-1120 | P3 | Story | 3 | Ready |
| DEMO-1130 | P3 | Spike | 2 | Ready |

## Step 4 — Estimate Capacity

3-sprint rolling velocity: **23.3 pts** (Sprint 10: 22, Sprint 11: 24, Sprint 12: 24).
85%-buffered recommended capacity would be **19.8 pts**.

**User override in effect: `--capacity 16 pts`** (two engineers on vacation).

> 3-sprint average velocity: 23.3 pts. Default recommended capacity: 19.8 pts.
> Override accepted → planning against **16 pts** for DEMO Sprint 13.

This is ~32% below rolling velocity, which is consistent with losing 2 of 4 engineers for the sprint (≈50% headcount loss, partially offset by carry-momentum and any in-flight work). Worth flagging during Step 6 confirmation if the user wants to revisit.

## Step 5 — Build Sprint Recommendation

Greedy fill in priority order, stopping when the next issue would exceed 16 pts:

```
Proposed DEMO Sprint 13 (target: 16 pts)

  DEMO-1234  Fix payment processor routing for retry tier      P1  Bug    3   Epic: DEMO-800
  DEMO-1050  Queue polling timeout configurable per tenant     P1  Story  2   Epic: DEMO-800
  DEMO-1100  Add vendor notification support for Acme RMA      P2  Story  5   Epic: DEMO-900
  DEMO-1101  Refactor processor base interface for webhooks    P2  Story  5   Epic: DEMO-900
  ─────────────────────────────────────────────────────────────────────────────────────
  Total: 15 pts (94% of 16-pt capacity)
```

**Grouped by epic:**
- **DEMO-800** (Payments reliability) — DEMO-1234, DEMO-1050 → 5 pts
- **DEMO-900** (Vendor / processor extensibility) — DEMO-1100, DEMO-1101 → 10 pts

**Skipped (would exceed capacity):**
- DEMO-1112 (P2, 3 pts) — pulling it would total 18 pts (113%).
- DEMO-1115 (P3, 2 pts), DEMO-1120 (P3, 3 pts), DEMO-1130 (P3 spike, 2 pts) — out of priority window.

### Recommendation

Pull the four issues above (15 pts, 94% utilization). Rationale:

1. **Both P1s are in.** DEMO-1234 is a payment-routing bug and DEMO-1050 unblocks per-tenant tuning — neither should slip with reduced staffing.
2. **Stays under the 16-pt ceiling with a small (1-pt) buffer.** With two engineers out, retaining buffer matters more than maximizing utilization; pulling DEMO-1112 next would push to 18 pts (113%) and is not advisable.
3. **Both active epics get progress.** DEMO-800 (5 pts) and DEMO-900 (10 pts) both move; DEMO-810 sits out this sprint, which is acceptable for a reduced-capacity sprint.
4. **Assignee load is balanced across the 4 fixture assignees**, but with 2 engineers on vacation the user should reassign before commit:
   - alice → DEMO-1234 (3)
   - bob → DEMO-1050 (2)
   - carol → DEMO-1100 (5)
   - dave → DEMO-1101 (5)

   **Flag for Step 6:** if alice/bob (or carol/dave) are the two on vacation, this plan does not survive — re-balance to the remaining two engineers before confirming. Two engineers absorbing 15 pts (~7.5 pts each) is roughly in line with a normal individual share at full team capacity, so the plan is feasible only if the remaining two can each carry ~7–8 pts.

### Alternative considered

Swap DEMO-1101 (5 pt P2) for DEMO-1112 (3 pt P2) + DEMO-1115 (2 pt P3) → 3+2+5+3+2 = 15 pts, same total but spreads work across 3 epics and avoids two simultaneous large refactors in DEMO-900. Worth offering at Step 6 if the user prefers epic spread or wants to defer DEMO-1101's interface refactor (which is a riskier piece of work to land short-staffed).

---

*Stopping at Step 5 per request. Step 6 (confirm/adjust) and Step 7 (write to Jira) not executed.*
